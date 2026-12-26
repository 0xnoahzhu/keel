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
    /// The row whose context menu is open.
    private var menuTargetId: String?

    init(coordinator: AlertsCoordinator, theme: KeelTheme) {
        self.coordinator = coordinator
        note = AlertsNoteStripView(insets: NSEdgeInsets(top: 2, left: 10, bottom: 6, right: 10), theme: theme)
        quietBar = AlertsQuietBarView(theme: theme)
        statusLabel = AlertsTextView(size: 12, lineHeight: 16, ink: .mutedOnGlass, wraps: true, theme: theme)
        alertsTitle = AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .mutedOnGlass, theme: theme)
        alertsBadge = KeelBadgeView(style: .neutralCount(""), theme: theme)
        symbolChip = KeelChip(title: "", isSelected: false, theme: theme)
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
        reuse(&alertRows, count: rows.count) { AlertListRowView(theme: self.theme) }
        for (view, row) in zip(alertRows, rows) {
            connect(view, to: row)
            view.show(
                row,
                editTitle: model.editAlertTitle,
                deleteTitle: model.deleteAlertTitle,
                levelEditor: model.levelEditor.flatMap { $0.ruleId == row.id ? $0 : nil },
                saveTitle: coordinator.store.localizer.string("alertwin.save"),
                cancelTitle: coordinator.store.localizer.string("alertwin.cancel")
            )
            view.isMenuTarget = coordinator.menus.isOpen && menuTargetId == row.id
        }
        alertsEmptyLabel.text = rows.isEmpty ? model.alertsEmptyText : ""

        let risks = model.riskRows
        risksTitle.text = model.risksTitle
        risksBadge.isHidden = model.riskCountText == nil
        risksBadge.style = .neutralCount(model.riskCountText ?? "")
        reuse(&riskRows, count: risks.count) { PositionRiskRowView(theme: self.theme) }
        for (view, risk) in zip(riskRows, risks) {
            connect(view, to: risk)
            view.show(risk)
            view.isMenuTarget = coordinator.menus.isOpen && menuTargetId == risk.id
        }
        risksEmptyLabel.text = risks.isEmpty ? model.risksEmptyText : ""

        quietBar.title.text = model.quietTitle
        quietBar.button.title = model.quietText ?? model.quietOffTitle
        quietBar.button.setAccessibilityLabel("\(model.quietTitle): \(quietBar.button.title)")
        quietBar.needsLayout = true
        footerLabel.text = model.alertsFooter
        return layoutIfChanged([
            rows, risks, model.levelEditor, model.riskCountText, statusLabel.text, alertsTitle.text, model.alertCountText,
            model.alertSymbolChip, addButton.title, alertsEmptyLabel.text, risksTitle.text, risksEmptyLabel.text,
            quietBar.title.text, quietBar.button.title, footerLabel.text
        ])
    }

    private func reuse<Row: NSView>(_ rows: inout [Row], count: Int, make: () -> Row) {
        while rows.count > count {
            rows.removeLast().removeFromSuperview()
        }
        while rows.count < count {
            let row = make()
            addSubview(row)
            rows.append(row)
        }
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
        _ = arrange(width: bounds.width) { view, frame in
            view.frame = frame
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
            view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -4))
        } else if let view = riskRows.first(where: \.isSelected) {
            view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -4))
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
    private var isHovered = false { didSet { needsDisplay = true } }

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    /// A double click.
    func open() {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
        } else if event.clickCount == 2 {
            open()
        } else if event.clickCount == 1 {
            onPick?()
        }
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
    let levelField: KeelTextField
    let saveLevelButton: KeelButton
    let cancelLevelButton: KeelButton
    fileprivate var isMovingLevel = false

    override init(theme: KeelTheme) {
        sentenceLabel = AlertsTextView(size: 13, lineHeight: 16, ink: .onGlass, wraps: true, theme: theme)
        noteLabel = AlertsTextView(size: 12, lineHeight: 16, ink: .onGlass, wraps: true, theme: theme)
        noteLabel.strength = 0.85
        stateLabel = AlertsTextView(size: 11, lineHeight: 14, ink: .mutedOnGlass, wraps: true, theme: theme)
        editButton = KeelIconButton(symbolName: KeelDrawing.pencilSymbolName, accessibilityTitle: "", sizeStyle: .compact20, theme: theme)
        onSwitch = KeelSwitch(theme: theme)
        deleteButton = KeelIconButton(symbolName: "trash", accessibilityTitle: "", sizeStyle: .compact20, theme: theme)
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
        cancelTitle: String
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
        while afterSoundButtons.count > offers.count {
            afterSoundButtons.removeLast().removeFromSuperview()
        }
        while afterSoundButtons.count < offers.count {
            let button = KeelButton(title: "", size: .mini, theme: theme)
            addSubview(button)
            afterSoundButtons.append(button)
        }
        for (button, item) in zip(afterSoundButtons, offers) {
            button.title = item.title
            button.onAction = { [weak self] in self?.onCommand?(item.command) }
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

    private func arrange(width: CGFloat, place: (NSView, CGRect) -> Void) -> CGFloat {
        let controls: [NSView] = [editButton, onSwitch, deleteButton]
        let controlsWidth = controls.map(\.intrinsicContentSize.width).reduce(0, +) + Self.gap * CGFloat(controls.count)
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
            let size = control.intrinsicContentSize
            x -= size.width
            place(control, CGRect(x: x, y: (middle - size.height * 0.5).rounded(), width: size.width, height: size.height))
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
        KeelDrawing.drawSymbol(
            named: "bell", in: circle.insetBy(dx: 5, dy: 5), pointSize: 11.5, color: isRed ? theme.dangerFill : theme.warningFill
        )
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
