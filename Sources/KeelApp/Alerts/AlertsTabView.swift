import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The `Alerts` tab of the bell's popover: the person's alerts with their switches, then what Keel sees in the positions.
@MainActor
final class AlertsTabView: AlertsSurfaceView {
    private static let rowMargin: CGFloat = 8

    private let coordinator: AlertsCoordinator
    private var model: NotificationsViewModel { coordinator.notifications }

    /// The popover shows it above this column: what scrolls would take the only way back out of sight (`A121`).
    let note: AlertsNoteStripView
    /// The popover pins it below this column so Do Not Disturb is always in sight (`A129`).
    let quietBar: AlertsQuietBarView
    var quietButton: KeelPullDownButton { quietBar.button }
    let statusLabel: AlertsTextView
    private let alertsTitle: AlertsTextView
    private let alertsBadge: KeelBadgeView
    let symbolChip: KeelChip
    let addButton: KeelButton
    let alertsEmptyLabel: AlertsTextView
    private let risksTitle: AlertsTextView
    private let risksBadge: KeelBadgeView
    let risksEmptyLabel: AlertsTextView
    private let footerLabel: AlertsTextView
    private(set) var alertRows: [AlertListRowView] = []
    private(set) var riskRows: [PositionRiskRowView] = []
    private var alertRowsById: [String: AlertListRowView] = [:]
    private var riskRowsById: [String: PositionRiskRowView] = [:]
    /// The row whose context menu is open.
    private var menuTargetId: String?

    private enum RowThing: Equatable {
        case alert(String)
        case risk(String)
    }

    private enum RowControl: Equatable {
        case body
        case edit
        case toggle
        case delete
        case afterSound(AlertPostFireAction)
        case freeLine
        case saveLevel
        case cancelLevel
    }

    private struct RowPlace: Equatable {
        let topInWindow: CGFloat
        let height: CGFloat
    }

    private enum RowAction: Equatable {
        case pickAlert(String)
        case openAlert(String)
        case alertCommand(String, AlertRowCommand)
        case saveLevel(String)
        case cancelLevel(String)
        case pickRisk(String)
        case openRisk(String)
    }

    private struct StructureSnapshot: Equatable {
        struct AlertEntry: Equatable {
            let id: String
            let afterSound: [AlertRowCommand]
            let hasFreeLine: Bool
            let isMovingLevel: Bool
        }
        let alerts: [AlertEntry]
        let risks: [String]
    }

    private typealias PointerGuard = KeelPointerGuard<RowThing, RowControl, RowPlace, RowAction>

    private let pointerGuard: PointerGuard
    private var scrollTracker: KeelPointerScrollTracker?
    private var trackingAreaRef: NSTrackingArea?
    private var hoveredThing: RowThing?
    private var lastStructure = StructureSnapshot(alerts: [], risks: [])
    private var lastSpotStructure = StructureSnapshot(alerts: [], risks: [])
    private var lastRowFrames: [String: CGRect] = [:]
    private var pendingStructureReconcile = false

    init(coordinator: AlertsCoordinator, theme: KeelTheme) {
        self.coordinator = coordinator
        self.pointerGuard = PointerGuard(clock: coordinator.store.clock)
        note = AlertsNoteStripView(insets: NSEdgeInsets(top: 2, left: 10, bottom: 6, right: 10), theme: theme)
        quietBar = AlertsQuietBarView(theme: theme)
        statusLabel = AlertsTextView(size: 12, lineHeight: 16, ink: .mutedOnGlass, wraps: true, theme: theme)
        alertsTitle = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .mutedOnGlass, theme: theme)
        alertsBadge = KeelBadgeView(style: .neutralCount(""), theme: theme)
        symbolChip = KeelChip(title: "", isSelected: false, theme: theme)
        symbolChip.crossSize = 10
        addButton = KeelButton(title: "", role: .standard, size: .small, theme: theme)
        addButton.titleSize = 12
        alertsEmptyLabel = AlertsTextView(size: 12, lineHeight: 16, ink: .mutedOnGlass, wraps: true, theme: theme)
        risksTitle = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .mutedOnGlass, theme: theme)
        risksBadge = KeelBadgeView(style: .neutralCount(""), theme: theme)
        risksEmptyLabel = AlertsTextView(size: 12, lineHeight: 16, ink: .mutedOnGlass, wraps: true, theme: theme)
        footerLabel = AlertsTextView(size: 11, lineHeight: 14, ink: .mutedOnGlass, wraps: true, theme: theme)
        super.init(theme: theme)
        [statusLabel, alertsTitle, alertsBadge, symbolChip, addButton, alertsEmptyLabel, risksTitle, risksBadge,
         risksEmptyLabel, footerLabel].forEach(addSubview)

        addButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.model.addAlert()
            }
        }
        let showEveryAlert: () -> Void = { [weak self] in
            self?.model.showEveryAlert()
            self?.reclaimKeys()
        }
        symbolChip.onSelect = showEveryAlert
        symbolChip.onRemove = showEveryAlert
        quietButton.onPress = { [weak self] _ in self?.openQuietMenu() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            self?.cancelPointerState(clearHover: clearHover)
        }
    }

    func attachScrollView(_ scrollView: NSScrollView) {
        scrollTracker = KeelPointerScrollTracker(
            scrollView: scrollView,
            onScroll: { [weak self] isUserMechanism in
                self?.handleScroll(isUserMechanism: isUserMechanism)
            },
            onLiveScrollEnded: { [weak self] in
                self?.handleLiveScrollEnded()
            }
        )
    }

    func withProgrammaticScroll(_ run: () -> Void) {
        if let scrollTracker {
            scrollTracker.withProgrammaticScroll(run)
        } else {
            run()
        }
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        pointerGuard.noteSurfaceRevealed()
        pendingStructureReconcile = true
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func cancelPointerState(clearHover: Bool) {
        pointerGuard.noteSurfaceLostPointer()
        for row in alertRows { row.cancelChildPointerInteractions(clearHover: clearHover) }
        for row in riskRows { row.cancelChildPointerInteractions(clearHover: clearHover) }
        if clearHover { setHoveredThing(nil) }
    }

    private func setHoveredThing(_ next: RowThing?) {
        guard hoveredThing != next else { return }
        if let prev = hoveredThing {
            switch prev {
            case .alert(let id): alertRowsById[id]?.isHovered = false
            case .risk(let id): riskRowsById[id]?.isHovered = false
            }
        }
        hoveredThing = next
        if let next {
            switch next {
            case .alert(let id): alertRowsById[id]?.isHovered = true
            case .risk(let id): riskRowsById[id]?.isHovered = true
            }
        }
    }

    private func rowPlace(for view: NSView) -> RowPlace {
        let winRect = window != nil ? view.convert(view.bounds, to: nil) : view.frame
        return RowPlace(
            topInWindow: (winRect.maxY * 2).rounded() / 2,
            height: (winRect.height * 2).rounded() / 2
        )
    }

    private func spot(atWindowPoint winPt: CGPoint) -> PointerGuard.Spot {
        guard !isHiddenOrHasHiddenAncestor, bounds.width > 0, bounds.height > 0 else {
            return PointerGuard.Spot(windowPoint: winPt, isInside: false)
        }
        let localPt = convert(winPt, from: nil)
        let visible = visibleRect.intersection(bounds)
        guard visible.contains(localPt), KeelPointer.isExposedAt(winPt, in: self) else {
            return PointerGuard.Spot(windowPoint: winPt, isInside: false)
        }
        for rowView in alertRows where rowView.frame.contains(localPt) {
            guard let id = rowView.row?.id else { continue }
            let rowPt = rowView.convert(winPt, from: nil)
            let control = alertControl(in: rowView, at: rowPt)
            return PointerGuard.Spot(
                windowPoint: winPt,
                isInside: true,
                thing: .alert(id),
                control: control,
                place: rowPlace(for: rowView)
            )
        }
        for riskView in riskRows where riskView.frame.contains(localPt) {
            guard let id = riskView.row?.id else { continue }
            return PointerGuard.Spot(
                windowPoint: winPt,
                isInside: true,
                thing: .risk(id),
                control: .body,
                place: rowPlace(for: riskView)
            )
        }
        return PointerGuard.Spot(windowPoint: winPt, isInside: true, thing: nil, control: nil, place: nil)
    }

    private func alertControl(in rowView: AlertListRowView, at rowPt: CGPoint) -> RowControl {
        if !rowView.deleteButton.isHidden && rowView.deleteButton.frame.contains(rowPt) { return .delete }
        if !rowView.onSwitch.isHidden && rowView.onSwitch.frame.contains(rowPt) { return .toggle }
        if !rowView.editButton.isHidden && rowView.editButton.frame.contains(rowPt) { return .edit }
        if !rowView.saveLevelButton.isHidden && rowView.saveLevelButton.frame.contains(rowPt) { return .saveLevel }
        if !rowView.cancelLevelButton.isHidden && rowView.cancelLevelButton.frame.contains(rowPt) { return .cancelLevel }
        for (command, button) in rowView.afterSoundButtonsByCommand where !button.isHidden && button.frame.contains(rowPt) {
            switch command {
            case .freeLine: return .freeLine
            case .afterSound(let action): return .afterSound(action)
            default: break
            }
        }
        return .body
    }

    private func currentSpot(fallbackToWindowPointer: Bool) -> PointerGuard.Spot? {
        guard let winPt = pointerGuard.effectivePointerWindowPoint(
            in: self,
            usingWindowLocationFallback: fallbackToWindowPointer
        ) else {
            return nil
        }
        return spot(atWindowPoint: winPt)
    }

    private func validateActivePress() {
        guard pointerGuard.hasActivePress else { return }
        let invalidated = pointerGuard.validatePress { press in
            guard !isHiddenOrHasHiddenAncestor else { return false }
            switch press.thing {
            case .alert(let id):
                guard let view = alertRowsById[id], rowPlace(for: view) == press.initialPlace else { return false }
                let rowPt = view.convert(press.pressPointInWindow, from: nil)
                guard view.bounds.contains(rowPt) else { return false }
                return alertControl(in: view, at: rowPt) == press.control
            case .risk(let id):
                guard let view = riskRowsById[id], rowPlace(for: view) == press.initialPlace else { return false }
                return view.bounds.contains(view.convert(press.pressPointInWindow, from: nil))
            }
        }
        if invalidated, let press = pointerGuard.activePress {
            switch press.thing {
            case .alert(let id): alertRowsById[id]?.cancelChildPointerInteractions(clearHover: false)
            case .risk(let id): riskRowsById[id]?.cancelChildPointerInteractions(clearHover: false)
            }
        }
    }

    private func reconcileAfterStructureChange(fromLayout: Bool) {
        if pointerGuard.hasActivePress {
            validateActivePress()
        }
        let outcome = pointerGuard.reconcileAfterContentChange(
            armWhenSpotWasNil: true,
            fromLayout: fromLayout,
            isLayoutPending: isHiddenOrHasHiddenAncestor || bounds.width <= 0 || (!fromLayout && needsLayout)
        ) { [weak self] fallback in
            self?.currentSpot(fallbackToWindowPointer: fallback)
        }
        if outcome == .armedGuard || outcome == .clearHover {
            setHoveredThing(nil)
            for row in alertRows { row.cancelChildPointerInteractions(clearHover: true) }
            for row in riskRows { row.cancelChildPointerInteractions(clearHover: true) }
        }
        if pointerGuard.lastSpot != nil {
            lastSpotStructure = lastStructure
        }
    }

    private func handleScroll(isUserMechanism: Bool) {
        let isUser = isUserMechanism && (lastSpotStructure == lastStructure)
        let outcome = pointerGuard.noteScroll(isUserInitiated: isUser) { [weak self] fallback in
            self?.currentSpot(fallbackToWindowPointer: fallback)
        }
        if isUser {
            lastSpotStructure = lastStructure
            if let spot = pointerGuard.lastSpot, spot.isInside {
                setHoveredThing(spot.thing)
            } else {
                setHoveredThing(nil)
            }
        } else if outcome == .armedGuard || outcome == .clearHover {
            setHoveredThing(nil)
            for row in alertRows { row.cancelChildPointerInteractions(clearHover: true) }
            for row in riskRows { row.cancelChildPointerInteractions(clearHover: true) }
        }
    }

    private func handleLiveScrollEnded() {
        if lastSpotStructure == lastStructure {
            handleScroll(isUserMechanism: true)
        } else {
            reconcileAfterStructureChange(fromLayout: false)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let nextSpot = spot(atWindowPoint: event.locationInWindow)
        lastSpotStructure = lastStructure
        guard pointerGuard.notePointerMoved(to: nextSpot) else { return }
        setHoveredThing(nextSpot.isInside ? nextSpot.thing : nil)
    }

    override func mouseExited(with event: NSEvent) {
        if pointerGuard.hasActivePress {
            _ = pointerGuard.dragPress(isOverPressedControl: false)
            setHoveredThing(nil)
            return
        }
        pointerGuard.notePointerExited()
        setHoveredThing(nil)
    }

    private func makeAlertControlGate(
        alertId id: String,
        control: RowControl,
        action: RowAction
    ) -> KeelPointerControlGate {
        KeelPointerControlGate(
            allowsHover: { [weak self] _ in
                guard let self else { return true }
                return !self.pointerGuard.isHoverSuppressed
            },
            beginPress: { [weak self] winPt in
                guard let self else { return false }
                let current = self.spot(atWindowPoint: winPt)
                let prep = self.pointerGuard.prepareForPress(at: current)
                if prep == .armedGuard { self.setHoveredThing(nil) }
                self.lastSpotStructure = self.lastStructure
                guard current.thing == .alert(id), current.control == control else {
                    self.pointerGuard.swallowPress()
                    return false
                }
                return self.pointerGuard.beginPress(at: current, action: action)
            },
            dragPress: { [weak self] isInside in
                _ = self?.pointerGuard.dragPress(isOverPressedControl: isInside)
            },
            endPress: { [weak self] winPt, isInside, isExposed in
                guard let self else { return false }
                self.validateActivePress()
                let releaseSpot = self.spot(atWindowPoint: winPt)
                let resolved = self.pointerGuard.endPress(at: releaseSpot, isExposed: isExposed) { press in
                    guard isInside, press.thing == .alert(id), press.control == control else { return false }
                    if control == .toggle {
                        // A switch knob may be dragged horizontally beyond its resting frame while staying on the same row.
                        return self.alertRowsById[id] != nil
                    }
                    return releaseSpot.isInside && releaseSpot.thing == .alert(id) && releaseSpot.control == control
                }
                if releaseSpot.isInside, isExposed {
                    self.setHoveredThing(self.pointerGuard.isHoverSuppressed ? nil : releaseSpot.thing)
                    _ = self.pointerGuard.notePointerMoved(to: releaseSpot)
                    self.lastSpotStructure = self.lastStructure
                } else {
                    self.setHoveredThing(nil)
                    self.pointerGuard.notePointerExited()
                }
                return resolved == action
            }
        )
    }

    private func beginRowBodyPress(thing: RowThing, event: NSEvent) -> Bool {
        let winPt = event.locationInWindow
        let current = spot(atWindowPoint: winPt)
        let prep = pointerGuard.prepareForPress(at: current)
        if prep == .armedGuard { setHoveredThing(nil) }
        lastSpotStructure = lastStructure
        guard !pointerGuard.isGuarded(at: current), current.isInside, current.thing == thing, current.control == .body else {
            pointerGuard.swallowPress()
            return false
        }
        let clicks = pointerGuard.effectiveClickCount(event.clickCount, on: thing)
        let action: RowAction
        switch thing {
        case .alert(let id): action = clicks >= 2 ? .openAlert(id) : .pickAlert(id)
        case .risk(let id): action = clicks >= 2 ? .openRisk(id) : .pickRisk(id)
        }
        return pointerGuard.beginPress(at: current, action: action, resetsClickChain: false)
    }

    private func dragRowBodyPress(thing: RowThing, event: NSEvent) {
        validateActivePress()
        guard let press = pointerGuard.activePress, !press.isInvalidated else { return }
        let rowView: NSView? = switch thing {
        case .alert(let id): alertRowsById[id]
        case .risk(let id): riskRowsById[id]
        }
        guard let rowView else { return }
        let rowPt = rowView.convert(event.locationInWindow, from: nil)
        let inside = rowView.bounds.contains(rowPt)
            && visibleRect.intersection(bounds).contains(convert(event.locationInWindow, from: nil))
        _ = pointerGuard.dragPress(isOverPressedControl: inside)
    }

    private func endRowBodyPress(thing: RowThing, event: NSEvent) {
        if pointerGuard.isSwallowingPress {
            _ = pointerGuard.endPress(isExposed: false) { _ in false }
            return
        }
        validateActivePress()
        let winPt = event.locationInWindow
        let isExposed = KeelPointer.isExposedAt(winPt, in: self)
        let releaseSpot = spot(atWindowPoint: winPt)
        let resolved = pointerGuard.endPress(at: releaseSpot, isExposed: isExposed) { press in
            press.thing == thing
                && press.control == .body
                && releaseSpot.isInside
                && releaseSpot.thing == thing
                && releaseSpot.control == .body
        }
        if releaseSpot.isInside, isExposed {
            setHoveredThing(pointerGuard.isHoverSuppressed ? nil : releaseSpot.thing)
            _ = pointerGuard.notePointerMoved(to: releaseSpot)
            lastSpotStructure = lastStructure
        } else {
            setHoveredThing(nil)
            pointerGuard.notePointerExited()
        }
        guard let resolved else {
            pointerGuard.resetClickChain()
            return
        }
        switch resolved {
        case .pickAlert(let id):
            model.selectAlert(id)
            reclaimKeys()
        case .openAlert(let id):
            perform(.showChart, onAlert: id)
        case .pickRisk(let id):
            model.selectRisk(id)
            reclaimKeys()
        case .openRisk(let id):
            openRisk(id)
        case .alertCommand(let id, let command):
            perform(command, onAlert: id)
        case .saveLevel:
            Task { @MainActor [weak self] in await self?.model.commitLevel() }
        case .cancelLevel:
            model.cancelMovingLevel()
        }
    }

    /// Brings the open field of `Move Level…` into sight and gives it the keyboard. `false` when there is none.
    func giveKeysToLevelField() -> Bool {
        guard let row = alertRows.first(where: \.isMovingLevel) else { return false }
        row.scrollToVisible(row.bounds)
        return row.giveKeysToLevelField()
    }

    /// Returns `true` when the tab needs a new layout.
    func refresh() -> Bool {
        note.show([.alerts], from: coordinator)
        statusLabel.text = [model.quietText, model.alertsFrozenText].compactMap(\.self).joined(separator: "\n")
        alertsTitle.text = model.tabTitle(.alerts)
        alertsBadge.style = .neutralCount(model.alertCountText)
        symbolChip.isHidden = model.alertSymbolChip == nil
        symbolChip.title = model.alertSymbolChip ?? ""
        symbolChip.toolTip = model.alertSymbolChipTooltip
        addButton.title = model.addAlertTitle
        addButton.customToolTip = model.addAlertTooltip
        setAccessibilityLabel(model.tabTitle(.alerts))

        let rows = model.alertRows
        let sameAlertOrder = rows.count == alertRows.count && zip(rows, alertRows).allSatisfy { $0.id == $1.row?.id }
        let saveTitle = coordinator.store.localizer.string("alertwin.save")
        let cancelTitle = coordinator.store.localizer.string("alertwin.cancel")
        let menuIsOpen = coordinator.menus.isOpen
        if sameAlertOrder {
            for (row, view) in zip(rows, alertRows) {
                view.show(
                    row,
                    editTitle: model.editAlertTitle,
                    deleteTitle: model.deleteAlertTitle,
                    levelEditor: model.levelEditor.flatMap { $0.ruleId == row.id ? $0 : nil },
                    saveTitle: saveTitle,
                    cancelTitle: cancelTitle,
                    afterSoundGate: { [weak self] command in
                        guard let self else { return nil }
                        let ctrl: RowControl
                        switch command {
                        case .freeLine: ctrl = .freeLine
                        case .afterSound(let action): ctrl = .afterSound(action)
                        default: return nil
                        }
                        return self.makeAlertControlGate(alertId: row.id, control: ctrl, action: .alertCommand(row.id, command))
                    }
                )
                view.isMenuTarget = menuIsOpen && menuTargetId == row.id
            }
        } else {
            let wantedAlertIds = Set(rows.map(\.id))
            for (id, view) in alertRowsById where !wantedAlertIds.contains(id) {
                view.cancelChildPointerInteractions(clearHover: true)
                view.removeFromSuperview()
                alertRowsById[id] = nil
            }
            alertRows = rows.map { row in
                let view = alertRowView(for: row)
                view.show(
                    row,
                    editTitle: model.editAlertTitle,
                    deleteTitle: model.deleteAlertTitle,
                    levelEditor: model.levelEditor.flatMap { $0.ruleId == row.id ? $0 : nil },
                    saveTitle: saveTitle,
                    cancelTitle: cancelTitle,
                    afterSoundGate: { [weak self] command in
                        guard let self else { return nil }
                        let ctrl: RowControl
                        switch command {
                        case .freeLine: ctrl = .freeLine
                        case .afterSound(let action): ctrl = .afterSound(action)
                        default: return nil
                        }
                        return self.makeAlertControlGate(alertId: row.id, control: ctrl, action: .alertCommand(row.id, command))
                    }
                )
                view.isMenuTarget = menuIsOpen && menuTargetId == row.id
                return view
            }
        }
        alertsEmptyLabel.text = rows.isEmpty ? model.alertsEmptyText : ""

        let risks = model.riskRows
        risksTitle.text = model.risksTitle
        risksBadge.isHidden = model.riskCountText == nil
        risksBadge.style = .neutralCount(model.riskCountText ?? "")
        let sameRiskOrder = risks.count == riskRows.count && zip(risks, riskRows).allSatisfy { $0.id == $1.row?.id }
        if sameRiskOrder {
            for (risk, view) in zip(risks, riskRows) {
                view.show(risk)
                view.isMenuTarget = menuIsOpen && menuTargetId == risk.id
            }
        } else {
            let wantedRiskIds = Set(risks.map(\.id))
            for (id, view) in riskRowsById where !wantedRiskIds.contains(id) {
                view.cancelChildPointerInteractions(clearHover: true)
                view.removeFromSuperview()
                riskRowsById[id] = nil
            }
            riskRows = risks.map { risk in
                let view = riskRowView(for: risk)
                view.show(risk)
                view.isMenuTarget = menuIsOpen && menuTargetId == risk.id
                return view
            }
        }
        risksEmptyLabel.text = risks.isEmpty ? model.risksEmptyText : ""

        if menuIsOpen, let targetId = menuTargetId,
           alertRowsById[targetId] == nil && riskRowsById[targetId] == nil {
            menuTargetId = nil
            coordinator.store.presentContextMenu(nil)
        }

        let sameStructure: Bool
        if sameAlertOrder && sameRiskOrder && lastStructure.alerts.count == rows.count && lastStructure.risks.count == risks.count {
            let editorId = model.levelEditor?.ruleId
            sameStructure = zip(rows, lastStructure.alerts).allSatisfy { row, prev in
                row.id == prev.id
                    && (row.freeLine != nil) == prev.hasFreeLine
                    && (editorId == row.id) == prev.isMovingLevel
                    && row.afterSound.count == prev.afterSound.count
                    && zip(row.afterSound, prev.afterSound).allSatisfy { $0.command == $1 }
            }
        } else {
            sameStructure = false
        }
        let structureChanged = !sameStructure
        if structureChanged {
            lastStructure = StructureSnapshot(
                alerts: rows.map { row in
                    StructureSnapshot.AlertEntry(
                        id: row.id,
                        afterSound: row.afterSound.map(\.command),
                        hasFreeLine: row.freeLine != nil,
                        isMovingLevel: model.levelEditor?.ruleId == row.id
                    )
                },
                risks: risks.map(\.id)
            )
        }

        quietBar.title.text = model.quietTitle
        quietBar.button.title = model.quietText ?? model.quietOffTitle
        quietBar.button.setAccessibilityLabel("\(model.quietTitle): \(quietBar.button.title)")
        quietBar.needsLayout = true
        footerLabel.text = model.alertsFooter
        let needsNewLayout = layoutIfChanged([
            rows, risks, model.levelEditor, model.riskCountText, statusLabel.text, alertsTitle.text, model.alertCountText,
            model.alertSymbolChip, addButton.title, alertsEmptyLabel.text, risksTitle.text, risksEmptyLabel.text,
            quietBar.title.text, quietBar.button.title, footerLabel.text
        ])
        if structureChanged {
            pendingStructureReconcile = true
            if pointerGuard.hasActivePress { validateActivePress() }
            if !needsNewLayout {
                reconcileAfterStructureChange(fromLayout: false)
            }
        }
        return needsNewLayout
    }

    private func alertRowView(for row: AlertListRow) -> AlertListRowView {
        if let known = alertRowsById[row.id] { return known }
        let view = AlertListRowView(theme: theme)
        connect(view, to: row)
        alertRowsById[row.id] = view
        addSubview(view)
        return view
    }

    private func riskRowView(for risk: PositionRiskRow) -> PositionRiskRowView {
        if let known = riskRowsById[risk.id] { return known }
        let view = PositionRiskRowView(theme: theme)
        connect(view, to: risk)
        riskRowsById[risk.id] = view
        addSubview(view)
        return view
    }

    // MARK: Actions

    private func connect(_ view: AlertListRowView, to row: AlertListRow) {
        let id = row.id
        view.onPick = { [weak self] in
            self?.model.selectAlert(id)
            self?.reclaimKeys()
        }
        view.onCommand = { [weak self] in self?.perform($0, onAlert: id) }
        view.onOpenMenu = { [weak self, weak view] point in
            guard let self, let view else { return }
            self.openMenu(forAlert: id, at: point, in: view)
        }
        view.onTypeLevel = { [weak self] in self?.model.typeLevel($0) }
        view.onSaveLevel = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.model.commitLevel()
            }
        }
        view.onCancelLevel = { [weak self] in self?.model.cancelMovingLevel() }
        view.onBeginBodyPress = { [weak self] event in self?.beginRowBodyPress(thing: .alert(id), event: event) ?? false }
        view.onDragBodyPress = { [weak self] event in self?.dragRowBodyPress(thing: .alert(id), event: event) }
        view.onEndBodyPress = { [weak self] event in self?.endRowBodyPress(thing: .alert(id), event: event) }
        view.editButton.pointerGate = makeAlertControlGate(alertId: id, control: .edit, action: .alertCommand(id, .edit))
        view.onSwitch.pointerGate = makeAlertControlGate(alertId: id, control: .toggle, action: .alertCommand(id, .setOn(true)))
        view.deleteButton.pointerGate = makeAlertControlGate(alertId: id, control: .delete, action: .alertCommand(id, .delete))
        view.saveLevelButton.pointerGate = makeAlertControlGate(alertId: id, control: .saveLevel, action: .saveLevel(id))
        view.cancelLevelButton.pointerGate = makeAlertControlGate(alertId: id, control: .cancelLevel, action: .cancelLevel(id))
    }

    private func perform(_ command: AlertRowCommand, onAlert id: String) {
        reclaimKeys()
        Task { @MainActor in
            await self.model.perform(command, onAlert: id)
        }
    }

    private func openMenu(forAlert id: String, at point: CGPoint, in view: NSView) {
        menuTargetId = id
        coordinator.menus.open(model.alertMenu(for: id).map { entry in
            switch entry {
            case .separator:
                return .separator
            case .item(let button, let isChecked, let isDestructive):
                return .item(title: button.title, isChecked: isChecked ? true : nil, isDestructive: isDestructive) { [weak self] in
                    self?.perform(button.command, onAlert: id)
                }
            }
        }, at: point, in: view)
    }

    private func connect(_ view: PositionRiskRowView, to risk: PositionRiskRow) {
        let id = risk.id
        view.onPick = { [weak self] in
            self?.model.selectRisk(id)
            self?.reclaimKeys()
        }
        view.onOpen = { [weak self] in self?.openRisk(id) }
        view.onBeginBodyPress = { [weak self] event in self?.beginRowBodyPress(thing: .risk(id), event: event) ?? false }
        view.onDragBodyPress = { [weak self] event in self?.dragRowBodyPress(thing: .risk(id), event: event) }
        view.onEndBodyPress = { [weak self] event in self?.endRowBodyPress(thing: .risk(id), event: event) }
        view.onOpenMenu = { [weak self, weak view] point in
            guard let self, let view else { return }
            self.menuTargetId = id
            self.coordinator.menus.open([
                .item(title: risk.openTitle) { [weak self] in self?.openRisk(id) },
                .item(title: self.model.showInPortfolioTitle) { [weak self] in
                    Task { @MainActor in
                        await self?.model.showRiskInPortfolio(id)
                    }
                }
            ], at: point, in: view)
        }
    }

    private func openRisk(_ id: String) {
        Task { @MainActor in
            await self.model.openRisk(id)
        }
    }

    private func openQuietMenu() {
        let isQuiet = model.quietText != nil
        coordinator.menus.open([
            .item(title: model.quietForOneHourTitle) { [weak self] in self?.model.beQuietForOneHour() },
            .item(title: model.quietUntilNineTitle) { [weak self] in self?.model.beQuietUntilNine() },
            .separator,
            .item(title: model.quietOffTitle, isChecked: isQuiet ? nil : true) { [weak self] in self?.model.endQuiet() }
        ], under: quietButton)
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width) { _, _ in }
    }

    override func layout() {
        super.layout()
        var nextFrames: [String: CGRect] = [:]
        nextFrames.reserveCapacity(alertRows.count + riskRows.count)
        _ = arrange(width: bounds.width) { view, frame in
            view.frame = frame
            if let alertRow = view as? AlertListRowView, let id = alertRow.row?.id {
                nextFrames["a:\(id)"] = frame
            } else if let riskRow = view as? PositionRiskRowView, let id = riskRow.row?.id {
                nextFrames["r:\(id)"] = frame
            }
        }
        let framesChanged = nextFrames != lastRowFrames
        lastRowFrames = nextFrames
        if pendingStructureReconcile || (framesChanged && (pointerGuard.isTrackingPointer || pointerGuard.hasActivePress)) {
            pendingStructureReconcile = false
            reconcileAfterStructureChange(fromLayout: true)
        } else if pointerGuard.needsPostChangeCheck {
            reconcileAfterStructureChange(fromLayout: true)
        }
    }

    private func arrange(width: CGFloat, place: (NSView, CGRect) -> Void) -> CGFloat {
        var top: CGFloat = 0
        func text(_ label: AlertsTextView, above: CGFloat, below: CGFloat) {
            let height = label.height(forWidth: width - 32)
            guard height > 0 else {
                place(label, .zero)
                return
            }
            place(label, CGRect(x: 16, y: top + above, width: width - 32, height: height))
            top += above + height + below
        }
        func inOneLine(_ view: NSView, x: CGFloat, middle: CGFloat) -> CGFloat {
            let size = view.intrinsicContentSize
            place(view, CGRect(x: x, y: (middle - size.height * 0.5).rounded(), width: size.width, height: size.height))
            return x + size.width
        }
        text(statusLabel, above: 4, below: 2)

        var middle = top + 16
        var x = inOneLine(alertsTitle, x: 16, middle: middle) + 6
        x = inOneLine(alertsBadge, x: x, middle: middle) + 6
        if !symbolChip.isHidden {
            _ = inOneLine(symbolChip, x: x + 6, middle: middle)
        }
        _ = inOneLine(addButton, x: width - 12 - addButton.intrinsicContentSize.width, middle: middle)
        top += 32

        let rowWidth = width - Self.rowMargin * 2
        for row in alertRows {
            let height = row.height(forWidth: rowWidth)
            place(row, CGRect(x: Self.rowMargin, y: top, width: rowWidth, height: height))
            top += height
        }
        text(alertsEmptyLabel, above: 14, below: 14)

        middle = top + 8 + 7.5
        x = inOneLine(risksTitle, x: 16, middle: middle) + 6
        _ = inOneLine(risksBadge, x: x, middle: middle)
        top += 8 + 15 + 4
        for row in riskRows {
            let height = row.height(forWidth: rowWidth)
            place(row, CGRect(x: Self.rowMargin, y: top, width: rowWidth, height: height))
            top += height
        }
        text(risksEmptyLabel, above: 14, below: 14)

        text(footerLabel, above: 10, below: 8)
        return top
    }

    /// Keeps the selected alert or risk row in sight while the arrow keys walk the list (`A170`).
    func revealSelection() {
        if let view = alertRows.first(where: \.isSelected) {
            withProgrammaticScroll {
                view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -4))
            }
        } else if let view = riskRows.first(where: \.isSelected) {
            withProgrammaticScroll {
                view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -4))
            }
        }
    }
}

/// Do Not Disturb footer pinned under the scrolled alerts list (`A129`).
@MainActor
final class AlertsQuietBarView: AlertsSurfaceView {
    let title: AlertsTextView
    let button: KeelPullDownButton

    override init(theme: KeelTheme) {
        title = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .mutedOnGlass, theme: theme)
        button = KeelPullDownButton(title: "", size: .small, theme: theme)
        super.init(theme: theme)
        [title, button].forEach(addSubview)
    }

    private func stacks(forWidth width: CGFloat) -> Bool {
        title.intrinsicContentSize.width + 8 + button.intrinsicContentSize.width > max(0, width - 32)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        let buttonHeight = button.intrinsicContentSize.height
        if stacks(forWidth: width) {
            return 8 + title.intrinsicContentSize.height + 4 + buttonHeight + 8
        }
        return 8 + max(16, buttonHeight) + 8
    }

    override func layout() {
        super.layout()
        let width = bounds.width
        let titleSize = title.intrinsicContentSize
        let buttonSize = button.intrinsicContentSize
        if stacks(forWidth: width) {
            title.frame = CGRect(x: 16, y: 8, width: min(titleSize.width, max(0, width - 32)), height: titleSize.height)
            let buttonWidth = min(buttonSize.width, max(60, width - 32))
            button.frame = CGRect(x: max(16, width - 16 - buttonWidth), y: 8 + titleSize.height + 4, width: buttonWidth, height: buttonSize.height)
        } else {
            let middle = 8 + max(16, buttonSize.height) * 0.5
            let buttonWidth = min(buttonSize.width, max(60, width - 32))
            let buttonX = max(16, width - 16 - buttonWidth)
            button.frame = CGRect(x: buttonX, y: (middle - buttonSize.height * 0.5).rounded(), width: buttonWidth, height: buttonSize.height)
            title.frame = CGRect(x: 16, y: (middle - titleSize.height * 0.5).rounded(), width: min(titleSize.width, max(0, buttonX - 24)), height: titleSize.height)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        hairline(from: CGPoint(x: 10, y: 0.5), to: CGPoint(x: bounds.width - 10, y: 0.5), color: theme.separator)
    }
}

// MARK: - Row Ground

/// What the rows of the tab have in common: selection, hover, the ring while their menu is open, and the clicks.
@MainActor
class AlertsTabRowView: AlertsSurfaceView {
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true } } }
    var isMenuTarget = false { didSet { if isMenuTarget != oldValue { needsDisplay = true } } }
    var onPick: (() -> Void)?
    var onOpenMenu: ((CGPoint) -> Void)?
    var onBeginBodyPress: ((NSEvent) -> Bool)?
    var onDragBodyPress: ((NSEvent) -> Void)?
    var onEndBodyPress: ((NSEvent) -> Void)?
    var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var isTrackingBodyPress = false

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    /// A double click.
    func open() {}

    func cancelChildPointerInteractions(clearHover: Bool = false) {
        isTrackingBodyPress = false
        if clearHover { isHovered = false }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        if let onBeginBodyPress {
            isTrackingBodyPress = onBeginBodyPress(event)
            return
        }
        if event.clickCount == 2 {
            open()
        } else if event.clickCount == 1 {
            onPick?()
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTrackingBodyPress else { return }
        onDragBodyPress?(event)
    }

    override func mouseUp(with event: NSEvent) {
        guard isTrackingBodyPress else { return }
        isTrackingBodyPress = false
        onEndBodyPress?(event)
    }

    override func rightMouseDown(with event: NSEvent) {
        onOpenMenu?(convert(event.locationInWindow, from: nil))
    }

    override func accessibilityPerformPress() -> Bool {
        onPick?()
        return true
    }

    override func accessibilityPerformShowMenu() -> Bool {
        onOpenMenu?(CGPoint(x: bounds.midX, y: bounds.maxY - 6))
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        if isSelected {
            KeelDrawing.fillRoundedRect(bounds, radius: 7, color: theme.selectedRowOverlay)
        }
        if isHovered {
            KeelDrawing.fillRoundedRect(bounds, radius: 7, color: theme.hoverOverlay)
        }
        if isMenuTarget {
            KeelDrawing.strokeRoundedRect(bounds.insetBy(dx: 0.75, dy: 0.75), radius: 7, lineWidth: 1.5, color: theme.tint)
        }
    }
}

// MARK: - One Alert

/// One alert: its sentence, the note, where it stands, a pencil, its switch and the trash.
@MainActor
final class AlertListRowView: AlertsTabRowView {
    /// Matches `NotificationGlyph.size` (`24 pt`) so text under "Alerts" and "From Your Positions" starts on one vertical line.
    private static let bellSize: CGFloat = NotificationGlyph.size
    private static let textEdge: CGFloat = 8 + bellSize + 9
    private static let gap: CGFloat = KeelMetrics.tableRowButtonGap

    var onCommand: ((AlertRowCommand) -> Void)?
    var onTypeLevel: ((String) -> Void)?
    var onSaveLevel: (() -> Void)?
    var onCancelLevel: (() -> Void)?

    private(set) var row: AlertListRow?
    let sentenceLabel: AlertsTextView
    let noteLabel: AlertsTextView
    let stateLabel: AlertsTextView
    let editButton: KeelIconButton
    let onSwitch: KeelSwitch
    let deleteButton: KeelIconButton
    /// `Free a Line…` when it has none; `Not Again Today` and `Move Level…`, once it has sounded today.
    private(set) var afterSoundButtons: [KeelButton] = []
    private(set) var afterSoundButtonsByCommand: [AlertRowCommand: KeelButton] = [:]
    let levelField: KeelTextField
    let saveLevelButton: KeelButton
    let cancelLevelButton: KeelButton
    fileprivate var isMovingLevel = false

    override func cancelChildPointerInteractions(clearHover: Bool = false) {
        super.cancelChildPointerInteractions(clearHover: clearHover)
        editButton.cancelActivePointerInteraction(clearHover: clearHover)
        onSwitch.cancelActivePointerInteraction()
        deleteButton.cancelActivePointerInteraction(clearHover: clearHover)
        saveLevelButton.cancelActivePointerInteraction(clearHover: clearHover)
        cancelLevelButton.cancelActivePointerInteraction(clearHover: clearHover)
        for button in afterSoundButtons {
            button.cancelActivePointerInteraction(clearHover: clearHover)
        }
    }

    override init(theme: KeelTheme) {
        sentenceLabel = AlertsTextView(size: 13, lineHeight: 16, ink: .onGlass, wraps: true, theme: theme)
        noteLabel = AlertsTextView(size: 12, lineHeight: 16, ink: .onGlass, wraps: true, theme: theme)
        noteLabel.strength = 0.85
        stateLabel = AlertsTextView(size: 11, lineHeight: 14, ink: .mutedOnGlass, wraps: true, theme: theme)
        editButton = KeelIconButton(icon: .pencil, accessibilityTitle: "", sizeStyle: .regular24, theme: theme)
        onSwitch = KeelSwitch(theme: theme)
        deleteButton = KeelIconButton(icon: .trash, accessibilityTitle: "", sizeStyle: .regular24, theme: theme)
        deleteButton.isDestructive = true
        levelField = KeelTextField(size: .small, alignment: .right, theme: theme)
        levelField.usesFiguresFont = true
        saveLevelButton = KeelButton(title: "", role: .primary, size: .small, theme: theme)
        cancelLevelButton = KeelButton(title: "", size: .small, theme: theme)
        super.init(theme: theme)
        [sentenceLabel, noteLabel, stateLabel, editButton, onSwitch, deleteButton,
         levelField, saveLevelButton, cancelLevelButton].forEach(addSubview)
        editButton.onAction = { [weak self] in self?.onCommand?(.edit) }
        onSwitch.onToggle = { [weak self] in self?.onCommand?(.setOn($0)) }
        deleteButton.onAction = { [weak self] in self?.onCommand?(.delete) }
        levelField.onTextChanged = { [weak self] in self?.onTypeLevel?($0) }
        saveLevelButton.onAction = { [weak self] in self?.onSaveLevel?() }
        cancelLevelButton.onAction = { [weak self] in self?.onCancelLevel?() }
    }

    override func open() { onCommand?(.showChart) }

    func show(
        _ next: AlertListRow,
        editTitle: String,
        deleteTitle: String,
        levelEditor: AlertLevelEditor?,
        saveTitle: String,
        cancelTitle: String,
        afterSoundGate: ((AlertRowCommand) -> KeelPointerControlGate?)? = nil
    ) {
        row = next
        isSelected = next.isSelected
        sentenceLabel.text = next.sentence
        sentenceLabel.strength = next.isOn ? 1 : 0.55
        noteLabel.text = next.note
        stateLabel.text = next.stateText
        stateLabel.toolTip = next.stateHelp
        setAccessibilityHelp(next.stateHelp)
        editButton.toolTip = editTitle
        editButton.setAccessibilityLabel(editTitle)
        onSwitch.isOn = next.isOn
        onSwitch.toolTip = next.switchTooltip
        onSwitch.setAccessibilityLabel(next.sentence)
        deleteButton.toolTip = deleteTitle
        deleteButton.setAccessibilityLabel(deleteTitle)
        setAccessibilityLabel([next.sentence, next.note, next.stateText].filter { !$0.isEmpty }.spokenList())
        setAccessibilitySelected(next.isSelected)

        let offers = [next.freeLine].compactMap(\.self) + next.afterSound
        let wantedCommands = Set(offers.map(\.command))
        for (command, button) in afterSoundButtonsByCommand where !wantedCommands.contains(command) {
            button.cancelActivePointerInteraction(clearHover: true)
            button.removeFromSuperview()
            afterSoundButtonsByCommand[command] = nil
        }
        afterSoundButtons = offers.map { item in
            let button: KeelButton
            if let existing = afterSoundButtonsByCommand[item.command] {
                button = existing
            } else {
                let created = KeelButton(title: "", size: .mini, theme: theme)
                let command = item.command
                created.onAction = { [weak self] in self?.onCommand?(command) }
                created.pointerGate = afterSoundGate?(command)
                addSubview(created)
                afterSoundButtonsByCommand[command] = created
                button = created
            }
            button.title = item.title
            return button
        }

        let wasMovingLevel = isMovingLevel
        isMovingLevel = levelEditor != nil
        if wasMovingLevel, !isMovingLevel, hasKeys {
            reclaimKeys()
        }
        [levelField, saveLevelButton, cancelLevelButton].forEach { $0.isHidden = levelEditor == nil }
        if let levelEditor {
            levelField.text = levelEditor.text
            levelField.fieldGlass.hasError = !levelEditor.isValid
            levelField.setAccessibilityLabel(levelEditor.sentence)
            saveLevelButton.title = saveTitle
            saveLevelButton.isEnabled = levelEditor.isValid
            cancelLevelButton.title = cancelTitle
            if !wasMovingLevel { giveKeysToLevelField() }
        } else {
            levelField.fieldGlass.hasError = false
        }
        layoutIfChanged([next, levelEditor != nil, saveTitle, cancelTitle])
    }

    @discardableResult
    func giveKeysToLevelField() -> Bool {
        levelField.subviews.first { $0 is NSTextField }.map(giveKeys) ?? false
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width) { _, _ in }
    }

    override func layout() {
        super.layout()
        _ = arrange(width: bounds.width) { view, frame in
            view.frame = frame
        }
    }

    /// A round button stands over the middle of a room of 20, so that the sentence keeps its width and its lines.
    private static func room(of control: NSView) -> CGFloat {
        control is KeelIconButton ? KeelMetrics.minClickableSize : control.intrinsicContentSize.width
    }

    private func arrange(width: CGFloat, place: (NSView, CGRect) -> Void) -> CGFloat {
        let controls: [NSView] = [editButton, onSwitch, deleteButton]
        let controlsWidth = controls.map(Self.room(of:)).reduce(0, +) + Self.gap * CGFloat(controls.count)
        let textWidth = max(40, width - 6 - controlsWidth - Self.textEdge)

        let sentenceHeight = sentenceLabel.height(forWidth: textWidth)
        let noteBodyHeight = noteLabel.text.isEmpty ? 0 : noteLabel.height(forWidth: textWidth)
        let noteHeight: CGFloat = noteBodyHeight == 0 ? 0 : noteBodyHeight + 2
        let stateHeight = stateLabel.height(forWidth: textWidth)
        let levelRowHeight = KeelControlSize.small.height
        let extraHeight: CGFloat = isMovingLevel ? 6 + levelRowHeight + 4 : (afterSoundButtons.isEmpty ? 0 : 4 + KeelMetrics.controlHeightMini)
        let textHeight = sentenceHeight + noteHeight + 2 + stateHeight + extraHeight
        let height = max(44, textHeight + 8)

        var top = ((height - textHeight) * 0.5).rounded()
        place(sentenceLabel, CGRect(x: Self.textEdge, y: top, width: textWidth, height: sentenceHeight))
        top += sentenceHeight + 2
        place(noteLabel, CGRect(x: Self.textEdge, y: top, width: textWidth, height: noteBodyHeight))
        top += noteHeight
        place(stateLabel, CGRect(x: Self.textEdge, y: top, width: textWidth, height: stateHeight))
        top += stateHeight

        var x = Self.textEdge
        if isMovingLevel {
            let levelFont = KeelTypography.figures(ofSize: KeelControlSize.small.fontSize)
            let fieldWidth = max(108, ceil(KeelTypography.measureSingleLine(levelField.text, font: levelFont).width) + 28)
            for (view, viewWidth) in [
                (levelField as NSView, fieldWidth),
                (saveLevelButton as NSView, saveLevelButton.intrinsicContentSize.width),
                (cancelLevelButton as NSView, cancelLevelButton.intrinsicContentSize.width)
            ] {
                place(view, CGRect(x: x, y: top + 6, width: viewWidth, height: levelRowHeight))
                x += viewWidth + 6
            }
            afterSoundButtons.forEach { place($0, .zero) }
        } else {
            for button in afterSoundButtons {
                let size = button.intrinsicContentSize
                place(button, CGRect(x: x, y: top + 4, width: size.width, height: size.height))
                x += size.width + 6
            }
        }

        // The bell and the controls stay beside the sentence when more buttons stand below it.
        let middle = (height - extraHeight) * 0.5
        x = width - 6
        for control in controls.reversed() {
            let size = control.intrinsicContentSize, room = Self.room(of: control)
            x -= room
            place(control, CGRect(x: x - (size.width - room) * 0.5, y: (middle - size.height * 0.5).rounded(), width: size.width, height: size.height))
            x -= Self.gap
        }
        bellMiddle = middle
        return height
    }

    private var bellMiddle: CGFloat = 22

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let circle = CGRect(x: 8, y: bellMiddle - Self.bellSize * 0.5, width: Self.bellSize, height: Self.bellSize)
        let isRed = row?.freeLine != nil
        KeelDrawing.fillRoundedRect(circle, radius: Self.bellSize * 0.5, color: isRed ? theme.dangerSoft : theme.warningFill.withAlphaComponent(0.16))
        KeelDrawing.drawIcon(.bell, box: 12, in: circle, color: isRed ? theme.dangerFill : theme.warningFill)
    }
}

// MARK: - One Risk

/// Something in the positions that needs a look, such as an option that may be assigned.
@MainActor
final class PositionRiskRowView: AlertsTabRowView {
    private static let textEdge: CGFloat = 8 + NotificationGlyph.size + 9

    var onOpen: (() -> Void)?
    private(set) var row: PositionRiskRow?
    let titleLabel: AlertsTextView
    let textLabel: AlertsTextView

    override init(theme: KeelTheme) {
        titleLabel = AlertsTextView(size: 13, lineHeight: 16, ink: .onGlass, theme: theme)
        textLabel = AlertsTextView(size: 11, lineHeight: 14, ink: .mutedOnGlass, wraps: true, theme: theme)
        super.init(theme: theme)
        addSubview(titleLabel)
        addSubview(textLabel)
    }

    override func open() { onOpen?() }

    func show(_ next: PositionRiskRow) {
        row = next
        isSelected = next.isSelected
        titleLabel.text = next.title
        textLabel.text = next.text
        toolTip = next.title
        setAccessibilityLabel("\(next.title). \(next.text)")
        setAccessibilitySelected(next.isSelected)
        layoutIfChanged([next])
    }

    private func textHeight(forWidth width: CGFloat) -> CGFloat {
        16 + 2 + textLabel.height(forWidth: width - 6 - Self.textEdge)
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        max(44, textHeight(forWidth: width) + 8)
    }

    override func layout() {
        super.layout()
        let textWidth = bounds.width - 6 - Self.textEdge
        let height = textHeight(forWidth: bounds.width)
        let top = ((bounds.height - height) * 0.5).rounded()
        place(titleLabel, x: Self.textEdge, y: top, width: textWidth, height: 16)
        place(textLabel, x: Self.textEdge, y: top + 18, width: textWidth, height: height - 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let glyph = CGRect(
            x: 8,
            y: (bounds.height - NotificationGlyph.size) * 0.5,
            width: NotificationGlyph.size,
            height: NotificationGlyph.size
        )
        NotificationGlyph.draw(.optionRisk, in: glyph, theme: theme)
    }
}
