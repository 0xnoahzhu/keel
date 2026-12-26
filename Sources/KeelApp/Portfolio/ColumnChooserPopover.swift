import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Columns` chooser Liquid Glass popover (`PLAN.md` A02, `portfolio-columns-dark.png`, `portfolio.html` / `portfolio.css` / `portfolio.js` `chooser`).
///
/// Features:
/// - `600 pt` two-column layout anchored to `Columns…`:
///   - Left (`Shown, in order`): `Symbol` pinned first (`Always first`), remaining visible columns draggable (`>= 4 pt` lift,
///     `0.16 s` room, `Esc` revert, `⌥↑`/`⌥↓` keyboard reorder, zero Move Up/Down menu items per `ANSWERS.md`) with `×` hide buttons.
///   - Right: the field `Find a column` has the keyboard; below it the hidden columns in their nine groups with `+` show buttons.
///     Up and Down walk through them, Return adds the marked one, and with something typed the first (`A123`).
/// - `Reset to Default` and `Done` header buttons and footer hint.
@MainActor
public final class ColumnChooserPopover: KeelFlippedView, KeelThemeable {
    public static let bodyWidth: CGFloat = 600

    public var viewModel: PortfolioColumnChooserViewModel {
        didSet {
            guard viewModel != oldValue else { return }
            lastPlacement = nil
            bodyContentView.viewModel = viewModel
            needsLayout = true
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            guard localizer.language != oldValue.language else { return }
            lastPlacement = nil
            bodyContentView.localizer = localizer
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            lastPlacement = nil
            popoverView.theme = theme
            bodyContentView.theme = theme
            needsDisplay = true
        }
    }

    public var onMoveColumn: ((_ column: PortfolioColumnId, _ toIndex: Int) -> Void)? {
        didSet { bodyContentView.onMoveColumn = onMoveColumn }
    }
    public var onHideColumn: ((PortfolioColumnId) -> Void)? {
        didSet { bodyContentView.onHideColumn = onHideColumn }
    }
    public var onShowColumn: ((PortfolioColumnId) -> Void)? {
        didSet { bodyContentView.onShowColumn = onShowColumn }
    }
    public var onResetToDefault: (() -> Void)? {
        didSet { bodyContentView.onResetToDefault = onResetToDefault }
    }
    public var onClose: (() -> Void)? {
        didSet {
            popoverView.onCancel = onClose
            bodyContentView.onDone = onClose
        }
    }

    public let popoverView: KeelPopoverView
    private let bodyContentView: ColumnChooserBodyView

    public init(
        viewModel: PortfolioColumnChooserViewModel,
        localizer: Localizer = .english,
        theme: KeelTheme = .default,
        onClose: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.onClose = onClose
        self.bodyContentView = ColumnChooserBodyView(viewModel: viewModel, localizer: localizer, theme: theme)
        self.popoverView = KeelPopoverView(
            contentView: bodyContentView,
            contentInsets: NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 14),
            theme: theme,
            onCancel: onClose
        )
        super.init(frame: .zero)
        bodyContentView.onDone = onClose
        addSubview(popoverView)
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)
        setAccessibilityLabel(localizer.string("portfolio.chooser.title"))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var reorderController: KeelReorderController {
        bodyContentView.reorderController
    }

    /// What stands in the field `Find a column`.
    var searchText: String {
        get { bodyContentView.searchText }
        set { bodyContentView.searchText = newValue }
    }

    public var preferredBodySize: CGSize {
        CGSize(width: Self.bodyWidth, height: bodyContentView.preferredHeight + 24)
    }

    private var lastPlacement: (anchor: CGRect, containerBounds: CGRect, bodySize: CGSize, placed: KeelPlacedGeometry)?

    @discardableResult
    public func place(at anchor: CGRect, within containerBounds: CGRect) -> KeelPlacedGeometry {
        bodyContentView.roomForHeight = containerBounds.height - 16 - 24
        let bodySize = preferredBodySize
        if let last = lastPlacement,
           last.anchor == anchor,
           last.containerBounds == containerBounds,
           last.bodySize == bodySize,
           frame == containerBounds {
            return last.placed
        }
        if frame != containerBounds { frame = containerBounds }
        let placed = popoverView.place(
            at: anchor,
            bodySize: bodySize,
            preferredSide: .bottom,
            alignment: .end,
            gap: 6,
            bounds: containerBounds.insetBy(dx: 8, dy: 8)
        )
        lastPlacement = (anchor, containerBounds, bodySize, placed)
        return placed
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) {
            onClose?()
        }
    }
}

@MainActor
private final class ColumnChooserBodyView: KeelFlippedView, KeelThemeable {
    var viewModel: PortfolioColumnChooserViewModel {
        didSet {
            guard viewModel != oldValue else { return }
            syncFromViewModel()
        }
    }

    var localizer: Localizer {
        didSet {
            guard localizer.language != oldValue.language else { return }
            resetButton.title = localizer.string("portfolio.chooser.resetToDefault")
            doneButton.title = localizer.string("portfolio.chooser.done")
            syncFromViewModel()
        }
    }

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            resetButton.theme = theme
            doneButton.theme = theme
            shownListView.theme = theme
            addableListView.theme = theme
            findField.theme = theme
            needsDisplay = true
        }
    }

    /// What the window leaves free: the lists are shorter in a low one.
    var roomForHeight: CGFloat = .greatestFiniteMagnitude

    var onMoveColumn: ((_ column: PortfolioColumnId, _ toIndex: Int) -> Void)?
    var onHideColumn: ((PortfolioColumnId) -> Void)?
    var onShowColumn: ((PortfolioColumnId) -> Void)?
    var onResetToDefault: (() -> Void)?
    var onDone: (() -> Void)?

    let reorderController: KeelReorderController
    private let resetButton: KeelButton
    private let doneButton: KeelButton
    private let findField: KeelSearchField
    private let shownScrollView = KeelScrollView()
    private let shownListView: ShownColumnsDocumentView
    private let addableScrollView = KeelScrollView()
    private let addableListView: AddableColumnsDocumentView

    init(viewModel: PortfolioColumnChooserViewModel, localizer: Localizer, theme: KeelTheme) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.reorderController = KeelReorderController(axis: .vertical, pinnedIndices: [0], theme: theme)
        self.resetButton = KeelButton(
            title: localizer.string("portfolio.chooser.resetToDefault"),
            role: .destructive,
            size: .small,
            isEnabled: !viewModel.isDefault,
            theme: theme
        )
        self.doneButton = KeelButton(
            title: localizer.string("portfolio.chooser.done"),
            role: .primary,
            size: .small,
            theme: theme
        )
        self.findField = KeelSearchField(
            placeholder: localizer.string("portfolio.columns.find"),
            accessibilityLabel: localizer.string("portfolio.columns.find"),
            theme: theme
        )
        self.findField.cancelsAtOnce = true
        self.shownListView = ShownColumnsDocumentView(
            rows: viewModel.shownColumns,
            reorderController: reorderController,
            localizer: localizer,
            theme: theme
        )
        self.addableListView = AddableColumnsDocumentView(
            localizer: localizer,
            theme: theme
        )
        super.init(frame: .zero)

        for sv in [shownScrollView, addableScrollView] {
            sv.drawsBackground = false
            sv.borderType = .noBorder
            sv.hasVerticalScroller = true
            sv.hasHorizontalScroller = false
            sv.autohidesScrollers = true
        }
        shownScrollView.documentView = shownListView
        addableScrollView.documentView = addableListView

        addSubview(resetButton)
        addSubview(doneButton)
        addSubview(shownScrollView)
        addSubview(findField)
        addSubview(addableScrollView)

        resetButton.onAction = { [weak self] in self?.onResetToDefault?() }
        doneButton.onAction = { [weak self] in self?.onDone?() }

        findField.onTextChanged = { [weak self] _ in self?.showFound(fromTop: true) }
        findField.onMoveInResults = { [weak self] step in
            self?.addableListView.moveMark(by: step)
            return true
        }
        findField.onSubmit = { [weak self] _ in self?.addableListView.addMarked() }
        findField.onCancel = { [weak self] in self?.onDone?() }

        shownListView.onHideColumn = { [weak self] col in
            self?.onHideColumn?(col)
        }
        reorderController.onStateChanged = { [weak self] _ in
            self?.shownListView.syncRemoveBodies()
            self?.shownListView.needsDisplay = true
        }
        reorderController.onCommitMove = { [weak self] from, to in
            guard let self, self.viewModel.shownColumns.indices.contains(from) else { return }
            let col = self.viewModel.shownColumns[from].id
            self.onMoveColumn?(col, max(1, to))
        }
        addableListView.onShowColumn = { [weak self] col in
            self?.onShowColumn?(col)
        }

        syncFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var preferredHeight: CGFloat {
        let around: CGFloat = KeelMetrics.controlHeightSmall + 8 + 8 + 14
        return around + min(430, max(160, roomForHeight - around))
    }

    var searchText: String {
        get { findField.text }
        set {
            findField.text = newValue
            showFound(fromTop: true)
        }
    }

    private func showFound(fromTop: Bool) {
        let found = viewModel.found(findField.text, localizer: localizer)
        addableListView.show(found.groups, message: found.message, marksFirst: !findField.text.isEmpty, fromTop: fromTop)
        needsLayout = true
        if fromTop { addableListView.scroll(.zero) }
    }

    private func syncFromViewModel() {
        resetButton.isEnabled = !viewModel.isDefault
        shownListView.localizer = localizer
        shownListView.rows = viewModel.shownColumns
        addableListView.localizer = localizer
        findField.placeholder = localizer.string("portfolio.columns.find")
        findField.setAccessibilityLabel(findField.placeholder)
        shownListView.setAccessibilityLabel(localizer.string("portfolio.chooser.shownInOrder"))
        addableListView.setAccessibilityLabel(localizer.string("portfolio.chooser.title"))
        showFound(fromTop: false)

        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let doneSize = doneButton.intrinsicContentSize
        let resetSize = resetButton.intrinsicContentSize
        let headH = KeelMetrics.controlHeightSmall
        let doneFrame = CGRect(x: w - doneSize.width, y: 0, width: doneSize.width, height: doneSize.height)
        if doneButton.frame != doneFrame { doneButton.frame = doneFrame }
        let resetFrame = CGRect(x: doneFrame.minX - 8 - resetSize.width, y: 0, width: resetSize.width, height: resetSize.height)
        if resetButton.frame != resetFrame { resetButton.frame = resetFrame }

        let gap: CGFloat = 12
        let colW = floor((w - gap * 2) * 0.5)
        let footerY = bounds.height - 14
        let colsTop: CGFloat = headH + 8
        let colsH = max(80, footerY - 8 - colsTop)

        let shownFrame = CGRect(x: 0, y: colsTop + 15, width: colW, height: max(60, colsH - 15))
        if shownScrollView.frame != shownFrame { shownScrollView.frame = shownFrame }
        shownScrollView.fitDocument { _ in shownListView.totalHeight }

        let rightX = colW + gap * 2
        let rightW = max(80, w - rightX)
        let findFrame = CGRect(x: rightX, y: colsTop, width: rightW, height: findField.intrinsicContentSize.height)
        if findField.frame != findFrame { findField.frame = findFrame }
        let listTop = findFrame.maxY + 6
        let addableFrame = CGRect(x: rightX, y: listTop, width: rightW, height: max(60, colsTop + colsH - listTop))
        if addableScrollView.frame != addableFrame { addableScrollView.frame = addableFrame }
        addableScrollView.fitDocument { _ in addableListView.totalHeight }

    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let headH = KeelMetrics.controlHeightSmall
        let colsTop = headH + 8
        let headFont = KeelTypography.font(.headline, emphasized: true, tabularDigits: false)
        let subFont = KeelTypography.font(.subheadline, tabularDigits: false)

        KeelTypography.drawSingleLine(
            localizer.string("portfolio.chooser.title"),
            in: CGRect(x: 0, y: 0, width: max(0, resetButton.frame.minX - 8), height: headH),
            font: headFont,
            color: theme.glassInk,
            alignment: .left
        )

        KeelTypography.drawSingleLine(
            localizer.string("portfolio.chooser.shownInOrder"),
            in: CGRect(x: 0, y: colsTop, width: shownScrollView.frame.width, height: 14),
            font: subFont,
            color: theme.glassSecondaryInk,
            alignment: .left
        )

        // Vertical divider between left & right columns
        let sepX = shownScrollView.frame.maxX + 12
        theme.line.setFill()
        CGRect(x: sepX, y: colsTop, width: 0.5, height: max(0, addableScrollView.frame.maxY - colsTop)).fill(using: .sourceOver)

        let footerY = bounds.height - 14
        KeelTypography.drawSingleLine(
            localizer.string("portfolio.chooser.footerHint"),
            in: CGRect(x: 0, y: footerY, width: w, height: 14),
            font: subFont,
            color: theme.glassSecondaryInk,
            alignment: .left
        )
    }
}

@MainActor
private final class ShownColumnsDocumentView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    var rows: [PortfolioColumnChooserRowViewModel] {
        didSet {
            guard rows != oldValue else { return }
            syncRemoveBodies()
            needsDisplay = true
        }
    }
    let reorderController: KeelReorderController
    var localizer: Localizer
    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncRemoveBodies()
            needsDisplay = true
        }
    }
    var onHideColumn: ((PortfolioColumnId) -> Void)?

    private var selectedIndex: Int = 1
    private var hoveredIndex: Int?
    private var hoveredRemoveId: PortfolioColumnId?
    private var removeBodies: [PortfolioColumnId: KeelGlassBody] = [:]
    private var trackingAreaRef: NSTrackingArea?

    init(
        rows: [PortfolioColumnChooserRowViewModel],
        reorderController: KeelReorderController,
        localizer: Localizer,
        theme: KeelTheme
    ) {
        self.rows = rows
        self.reorderController = reorderController
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func accessibilityChildren() -> [Any]? {
        zip(rows, rowFrames()).map { row, rect in
            guard row.canHideAndMove else {
                return KeelChoiceElement.text(row.label, value: localizer.string("portfolio.chooser.alwaysFirst"), rect: rect, in: self)
            }
            return KeelChoiceElement.make(
                label: localizer.format("portfolio.columns.hideOne", row.label), help: row.tooltip, role: .button, rect: rect, in: self, isSelected: nil
            ) { [weak self] in self?.onHideColumn?(row.id) }
        }
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? ShownColumnsDocumentView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        guard let kids = accessibilityChildren() else { return nil }
        for kid in kids.reversed() {
            if let el = kid as? NSAccessibilityElement, el.accessibilityFrame().contains(screenPoint) { return el }
        }
        return nil
    }

    override func layout() {
        super.layout()
        syncRemoveBodies()
    }

    var totalHeight: CGFloat {
        CGFloat(rows.count) * 29 + 2
    }

    func rowFrames() -> [CGRect] {
        rows.indices.map { idx in
            CGRect(x: 0, y: CGFloat(idx) * 29, width: bounds.width, height: 28)
        }
    }

    private func hideHitRect(for rowRect: CGRect) -> CGRect {
        CGRect(x: max(0, rowRect.maxX - 24), y: (rowRect.midY - 10).rounded(), width: 20, height: 20)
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

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let frames = rowFrames()
        let hit = frames.firstIndex(where: { $0.contains(pt) })
        let nextRemove: PortfolioColumnId? = hit.flatMap { idx in
            guard rows.indices.contains(idx), rows[idx].canHideAndMove else { return nil }
            return hideHitRect(for: frames[idx]).contains(pt) ? rows[idx].id : nil
        }
        if hit != hoveredIndex || nextRemove != hoveredRemoveId {
            let oldRemove = hoveredRemoveId
            hoveredIndex = hit
            hoveredRemoveId = nextRemove
            toolTip = hit.flatMap { rows.indices.contains($0) ? rows[$0].tooltip : nil }
            if let oldRemove { removeBodies[oldRemove]?.needsDisplay = true }
            if let nextRemove { removeBodies[nextRemove]?.needsDisplay = true }
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredIndex != nil || hoveredRemoveId != nil {
            let oldRemove = hoveredRemoveId
            hoveredIndex = nil
            hoveredRemoveId = nil
            if let oldRemove { removeBodies[oldRemove]?.needsDisplay = true }
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let frames = rowFrames()
        guard let idx = frames.firstIndex(where: { $0.contains(pt) }), idx < rows.count else { return }
        let row = rows[idx]
        selectedIndex = idx
        if row.canHideAndMove && hideHitRect(for: frames[idx]).contains(pt) {
            onHideColumn?(row.id)
            return
        }
        if row.canHideAndMove {
            reorderController.beginPress(sourceIndex: idx, anchorPoint: pt, itemFrames: frames)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        reorderController.updateDrag(currentPoint: pt)
    }

    override func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        // The mark goes with the column: Delete and Option with an arrow act on what was dragged.
        if let move = reorderController.endPress(at: pt).committedMove { select(move.to) }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, reorderController.cancelActiveDrag() {
            return
        }
        if event.modifierFlags.contains(.option) {
            if event.keyCode == 126 {
                if reorderController.moveByKeyboard(from: selectedIndex, delta: -1, itemCount: rows.count) {
                    selectedIndex = max(1, selectedIndex - 1)
                }
                return
            } else if event.keyCode == 125 {
                if reorderController.moveByKeyboard(from: selectedIndex, delta: 1, itemCount: rows.count) {
                    selectedIndex = min(max(1, rows.count - 1), selectedIndex + 1)
                }
                return
            }
        } else if event.keyCode == 126 || event.keyCode == 125 {
            select(selectedIndex + (event.keyCode == 126 ? -1 : 1))
            return
        } else if event.keyCode == 51 || event.keyCode == 117, rows.indices.contains(selectedIndex), rows[selectedIndex].canHideAndMove {
            onHideColumn?(rows[selectedIndex].id)
            return
        }
        super.keyDown(with: event)
    }

    private func select(_ index: Int) {
        selectedIndex = max(0, min(rows.count - 1, index))
        needsDisplay = true
        let frames = rowFrames()
        if frames.indices.contains(selectedIndex) { scrollToVisible(frames[selectedIndex]) }
    }

    func syncRemoveBodies() {
        let frames = rowFrames()
        let wantedIds = Set(rows.filter(\.canHideAndMove).map(\.id))
        for (id, body) in removeBodies where !wantedIds.contains(id) {
            body.removeFromSuperview()
            removeBodies[id] = nil
        }
        for (idx, row) in rows.enumerated() where row.canHideAndMove && idx < frames.count {
            let dy = reorderController.translation(forItemAt: idx)
            let rect = hideHitRect(for: frames[idx].offsetBy(dx: 0, dy: dy))
            let body: KeelGlassBody
            if let existing = removeBodies[row.id] {
                body = existing
            } else {
                let created = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                let colId = row.id
                created.frame = rect
                created.onDraw = { [weak self] localRect in self?.drawRemoveButton(id: colId, in: localRect) }
                addSubview(created)
                removeBodies[row.id] = created
                body = created
            }
            if body.theme != theme {
                body.theme = theme
                body.needsDisplay = true
            }
            if body.frame != rect { body.frame = rect }
        }
    }

    private func drawRemoveButton(id: PortfolioColumnId, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        if hoveredRemoveId == id, !theme.isWindowInactive {
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.glassGlow)
        }
        KeelDrawing.drawCross(in: rect.insetBy(dx: 5, dy: 5), radius: 3.4, lineWidth: 1.1, color: theme.glassInk)
    }

    override func draw(_ dirtyRect: NSRect) {
        let frames = rowFrames()
        let bodyFont = KeelTypography.font(.body, tabularDigits: false)
        let subFont = KeelTypography.font(.subheadline, tabularDigits: false)

        // Draw non-lifted rows first, lifted row last
        let orderedIndices = Array(rows.indices).sorted { a, b in
            let aLift = reorderController.isItemLifted(at: a)
            let bLift = reorderController.isItemLifted(at: b)
            if aLift == bLift { return a < b }
            return !aLift
        }

        for idx in orderedIndices where idx < frames.count {
            let row = rows[idx]
            let dy = reorderController.translation(forItemAt: idx)
            let rect = frames[idx].offsetBy(dx: 0, dy: dy)
            let lifted = reorderController.isItemLifted(at: idx)

            let fill = lifted ? theme.liftedSurface : theme.panel
            KeelDrawing.fillRoundedRect(rect, radius: 5, color: fill)
            if hoveredIndex == idx && !lifted {
                KeelDrawing.fillRoundedRect(rect, radius: 5, color: theme.hoverOverlay)
            }
            if lifted || (idx == min(selectedIndex, rows.count - 1) && window?.firstResponder === self) {
                KeelDrawing.strokeRoundedRect(rect, radius: 5, lineWidth: 1.0, color: theme.accent)
            }

            if row.canHideAndMove {
                // 6-dot drag grip (`⋮⋮`)
                let gx = rect.minX + 11.5
                let gy = rect.midY - 4.5
                for r in 0..<3 {
                    for c in 0..<2 {
                        let dot = CGRect(x: gx + CGFloat(c) * 4, y: gy + CGFloat(r) * 4, width: 1.8, height: 1.8)
                        KeelDrawing.fillRoundedRect(dot, radius: 0.9, color: theme.muted)
                    }
                }
            }

            if row.isPinnedFirst {
                let pinLabel = localizer.string("portfolio.chooser.alwaysFirst")
                let pinW = KeelTypography.measureSingleLine(pinLabel, font: subFont).width + 6
                KeelTypography.drawSingleLine(
                    row.label,
                    in: CGRect(x: rect.minX + 30, y: rect.minY, width: max(0, rect.width - 34 - pinW), height: rect.height),
                    font: bodyFont,
                    color: theme.text,
                    alignment: .left
                )
                KeelTypography.drawSingleLine(
                    pinLabel,
                    in: CGRect(x: rect.maxX - 4 - pinW, y: rect.minY, width: pinW, height: rect.height),
                    font: subFont,
                    color: theme.muted,
                    alignment: .right
                )
            } else {
                KeelTypography.drawSingleLine(
                    row.label,
                    in: CGRect(x: rect.minX + 30, y: rect.minY, width: max(0, rect.width - 58), height: rect.height),
                    font: bodyFont,
                    color: theme.text,
                    alignment: .left
                )
            }
        }
    }
}

@MainActor
private final class AddableColumnsDocumentView: KeelFlippedView, KeelThemeable {
    private var groups: [PortfolioColumnChooserGroupViewModel] = []
    private var message: String?
    /// Which of the items Return adds.
    private var marked: Int?
    var localizer: Localizer
    var theme: KeelTheme {
        didSet {
            syncAddBodies()
            needsDisplay = true
        }
    }
    var onShowColumn: ((PortfolioColumnId) -> Void)?

    private static let headHeight: CGFloat = 20
    private static let pitch: CGFloat = 29

    private enum Entry {
        case header(String, CGRect)
        case item(PortfolioColumnChooserAddItemViewModel, CGRect)
    }
    private var entries: [Entry] = []
    private var hoveredItemId: PortfolioColumnId?
    private var addBodies: [PortfolioColumnId: KeelGlassBody] = [:]
    private var trackingAreaRef: NSTrackingArea?

    init(
        localizer: Localizer,
        theme: KeelTheme
    ) {
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    private func addHitRect(for rowRect: CGRect) -> CGRect {
        CGRect(x: max(0, rowRect.maxX - 24), y: (rowRect.midY - 10).rounded(), width: 20, height: 20)
    }

    private func syncAddBodies() {
        let wantedIds = Set(message == nil ? items.map(\.item.id) : [])
        for (id, body) in addBodies where !wantedIds.contains(id) {
            body.removeFromSuperview()
            addBodies[id] = nil
        }
        guard message == nil else { return }
        for (item, rowRect) in items {
            let rect = addHitRect(for: rowRect)
            let body: KeelGlassBody
            if let existing = addBodies[item.id] {
                body = existing
            } else {
                let created = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                let colId = item.id
                created.frame = rect
                created.onDraw = { [weak self] localRect in self?.drawAddButton(id: colId, in: localRect) }
                addSubview(created)
                addBodies[item.id] = created
                body = created
            }
            if body.theme != theme {
                body.theme = theme
                body.needsDisplay = true
            }
            if body.frame != rect { body.frame = rect }
        }
    }

    private func drawAddButton(id: PortfolioColumnId, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        if hoveredItemId == id, !theme.isWindowInactive {
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.glassGlow)
        }
        KeelDrawing.drawStepSign(in: rect, isPlus: true, color: theme.glassInk)
    }

    /// `marksFirst`: something was typed, and Return adds the first hit. Elsewhere the mark stays where the arrows have put it.
    func show(_ groups: [PortfolioColumnChooserGroupViewModel], message: String?, marksFirst: Bool, fromTop: Bool) {
        self.groups = groups
        self.message = message
        recomputeItems()
        let last = items.count - 1
        marked = last < 0 ? nil : fromTop || marked == nil ? (marksFirst ? 0 : nil) : marked.map { min($0, last) }
        syncAddBodies()
        needsDisplay = true
    }

    func moveMark(by step: Int) {
        guard !items.isEmpty else { return }
        let next = marked.map { max(0, min(items.count - 1, $0 + step)) } ?? 0
        marked = next
        scrollToVisible(items[next].rect)
        needsDisplay = true
    }

    func addMarked() {
        guard let marked, items.indices.contains(marked) else { return }
        onShowColumn?(items[marked].item.id)
    }

    private var items: [(item: PortfolioColumnChooserAddItemViewModel, rect: CGRect)] {
        entries.compactMap { if case .item(let item, let rect) = $0 { (item, rect) } else { nil } }
    }

    override func accessibilityChildren() -> [Any]? {
        guard message == nil else { return message.map { [KeelChoiceElement.text($0, rect: bounds, in: self)] } }
        return entries.map { entry in
            switch entry {
            case .header(let title, let rect): KeelChoiceElement.text(title, rect: rect, in: self)
            case .item(let item, let rect):
                KeelChoiceElement.make(
                    label: localizer.format("portfolio.columns.showOne", item.label), help: item.tooltip, role: .button, rect: addHitRect(for: rect), in: self,
                    isSelected: nil
                ) { [weak self] in self?.onShowColumn?(item.id) }
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var totalHeight: CGFloat {
        recomputeHeight(forWidth: max(180, bounds.width))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        recomputeItems()
        syncAddBodies()
    }

    @discardableResult
    private func recomputeHeight(forWidth w: CGFloat) -> CGFloat {
        if groups.isEmpty { return 36 }
        var y: CGFloat = 0
        for grp in groups {
            y += Self.headHeight + 1 + CGFloat(grp.items.count) * Self.pitch
        }
        return y + 2
    }

    private func recomputeItems() {
        entries.removeAll()
        let w = max(120, bounds.width)
        var y: CGFloat = 0
        for grp in groups {
            // A group begins 6 below the one before, the first one 6 below the edge.
            entries.append(.header(grp.title, CGRect(x: 0, y: y + 6, width: w, height: 14)))
            y += Self.headHeight + 1
            for item in grp.items {
                entries.append(.item(item, CGRect(x: 0, y: y, width: w, height: Self.pitch - 1)))
                y += Self.pitch
            }
        }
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

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        var hit: PortfolioColumnId?
        var tip: String?
        for entry in entries {
            if case .item(let item, let r) = entry, r.contains(pt) {
                hit = item.id
                tip = item.tooltip
                break
            }
        }
        toolTip = tip
        if hit != hoveredItemId {
            let previous = hoveredItemId
            hoveredItemId = hit
            if let previous { addBodies[previous]?.needsDisplay = true }
            if let hit { addBodies[hit]?.needsDisplay = true }
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let previous = hoveredItemId {
            hoveredItemId = nil
            addBodies[previous]?.needsDisplay = true
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        for entry in entries {
            if case .item(let item, let r) = entry, r.contains(pt) {
                onShowColumn?(item.id)
                return
            }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let subFont = KeelTypography.font(.subheadline, tabularDigits: false)
        let bodyFont = KeelTypography.font(.body, tabularDigits: false)

        if let message {
            KeelTypography.drawSingleLine(
                message,
                in: CGRect(x: 0, y: 4, width: bounds.width, height: 20),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.glassSecondaryInk,
                alignment: .left
            )
            return
        }

        let markedId = marked.flatMap { items.indices.contains($0) ? items[$0].item.id : nil }
        for entry in entries {
            switch entry {
            case .header(let title, let hRect):
                KeelTypography.drawSingleLine(title, in: hRect, font: subFont, color: theme.glassSecondaryInk, alignment: .left)
            case .item(let item, let rect):
                KeelDrawing.fillRoundedRect(rect, radius: 5, color: theme.panel)
                if hoveredItemId == item.id || markedId == item.id {
                    KeelDrawing.fillRoundedRect(rect, radius: 5, color: theme.hoverOverlay)
                }
                if markedId == item.id { KeelDrawing.strokeRoundedRect(rect, radius: 5, lineWidth: 1, color: theme.accent) }
                KeelTypography.drawSingleLine(
                    item.label,
                    in: CGRect(x: rect.minX + 4, y: rect.minY, width: max(0, rect.width - 30), height: rect.height),
                    font: bodyFont,
                    color: theme.text,
                    alignment: .left
                )
            }
        }
    }
}
