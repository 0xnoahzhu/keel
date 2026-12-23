import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Columns` chooser Liquid Glass popover (`PLAN.md` A02, `portfolio-columns-dark.png`, `portfolio.html` / `portfolio.css` / `portfolio.js` `chooser`).
///
/// Features:
/// - `520 pt` two-column layout anchored to `Columns…`:
///   - Left (`Shown, in order`): `Symbol` pinned first (`Always first`), remaining visible columns draggable (`>= 4 pt` lift,
///     `0.16 s` room, `Esc` revert, `⌥↑`/`⌥↓` keyboard reorder, zero Move Up/Down menu items per `ANSWERS.md`) with `×` hide buttons.
///   - Right: hidden columns grouped by `Position`, `Price`, `P&L`, and `Risk` with `+` show buttons.
/// - `Reset to Default` and `Done` header buttons, footer hint, and optional inline Undo note bar.
@MainActor
public final class ColumnChooserPopover: KeelFlippedView, KeelThemeable {
    public static let bodyWidth: CGFloat = 520

    public var viewModel: PortfolioColumnChooserViewModel {
        didSet {
            bodyContentView.viewModel = viewModel
            needsLayout = true
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            bodyContentView.localizer = localizer
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
    public var onUndoColumnChange: (() -> Void)? {
        didSet { bodyContentView.onUndoColumnChange = onUndoColumnChange }
    }
    public var onDismissNote: (() -> Void)? {
        didSet { bodyContentView.onDismissNote = onDismissNote }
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
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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

    public var preferredBodySize: CGSize {
        CGSize(width: Self.bodyWidth, height: bodyContentView.preferredHeight + 24)
    }

    @discardableResult
    public func place(at anchor: CGRect, within containerBounds: CGRect) -> KeelPlacedGeometry {
        frame = containerBounds
        return popoverView.place(
            at: anchor,
            bodySize: preferredBodySize,
            preferredSide: .bottom,
            alignment: .center,
            bounds: containerBounds.insetBy(dx: 8, dy: 8)
        )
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
        didSet { syncFromViewModel() }
    }

    var localizer: Localizer {
        didSet {
            resetButton.title = localizer.string("portfolio.chooser.resetToDefault")
            doneButton.title = localizer.string("portfolio.chooser.done")
            syncFromViewModel()
        }
    }

    var theme: KeelTheme {
        didSet {
            resetButton.theme = theme
            doneButton.theme = theme
            shownListView.theme = theme
            addableListView.theme = theme
            noteBarView?.theme = theme
            needsDisplay = true
        }
    }

    var onMoveColumn: ((_ column: PortfolioColumnId, _ toIndex: Int) -> Void)?
    var onHideColumn: ((PortfolioColumnId) -> Void)?
    var onShowColumn: ((PortfolioColumnId) -> Void)?
    var onResetToDefault: (() -> Void)?
    var onDone: (() -> Void)?
    var onUndoColumnChange: (() -> Void)?
    var onDismissNote: (() -> Void)?

    let reorderController: KeelReorderController
    private let resetButton: KeelButton
    private let doneButton: KeelButton
    private let shownScrollView = NSScrollView()
    private let shownListView: ShownColumnsDocumentView
    private let addableScrollView = NSScrollView()
    private let addableListView: AddableColumnsDocumentView
    private var noteBarView: KeelNoteBarView?

    init(viewModel: PortfolioColumnChooserViewModel, localizer: Localizer, theme: KeelTheme) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.reorderController = KeelReorderController(axis: .vertical, pinnedIndices: [0], theme: theme)
        self.resetButton = KeelButton(
            title: localizer.string("portfolio.chooser.resetToDefault"),
            role: .standard,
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
        self.shownListView = ShownColumnsDocumentView(
            rows: viewModel.shownColumns,
            reorderController: reorderController,
            localizer: localizer,
            theme: theme
        )
        self.addableListView = AddableColumnsDocumentView(
            groups: viewModel.addableGroups,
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
            sv.scrollerStyle = .overlay
        }
        shownScrollView.documentView = shownListView
        addableScrollView.documentView = addableListView

        addSubview(resetButton)
        addSubview(doneButton)
        addSubview(shownScrollView)
        addSubview(addableScrollView)

        resetButton.onAction = { [weak self] in self?.onResetToDefault?() }
        doneButton.onAction = { [weak self] in self?.onDone?() }

        shownListView.onHideColumn = { [weak self] col in
            self?.onHideColumn?(col)
        }
        reorderController.onStateChanged = { [weak self] _ in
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

    /// The note at the foot with the gap above it; as high as its whole text needs.
    private func noteHeight(forWidth width: CGFloat) -> CGFloat {
        noteBarView.map { $0.preferredHeight(forWidth: width) + 6 } ?? 0
    }

    var preferredHeight: CGFloat {
        let columnsH = min(334, max(230, max(shownListView.totalHeight + 20, addableListView.totalHeight)))
        let noteH = noteHeight(forWidth: ColumnChooserPopover.bodyWidth - 24)
        return 24 + 8 + columnsH + 8 + 16 + noteH
    }

    private func syncFromViewModel() {
        resetButton.isEnabled = !viewModel.isDefault
        shownListView.localizer = localizer
        shownListView.rows = viewModel.shownColumns
        addableListView.localizer = localizer
        addableListView.groups = viewModel.addableGroups

        if let note = viewModel.inlineNote {
            let tone: KeelNoteTone
            switch note.kind {
            case .info: tone = .neutral
            case .warning: tone = .warning
            case .error: tone = .error
            }
            let model = KeelNoteBarModel(
                text: note.text,
                tone: tone,
                undoTitle: note.undoLabel != nil ? localizer.string("phrase.undo") : nil,
                dismissAccessibilityLabel: localizer.string("a11y.dismiss"),
                showsDismissButton: true
            )
            if let noteBarView {
                noteBarView.model = model
            } else {
                let bar = KeelNoteBarView(
                    model: model,
                    theme: theme,
                    onUndo: { [weak self] in self?.onUndoColumnChange?() },
                    onDismiss: { [weak self] in self?.onDismissNote?() }
                )
                addSubview(bar)
                noteBarView = bar
            }
        } else {
            noteBarView?.removeFromSuperview()
            noteBarView = nil
        }
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let doneSize = doneButton.intrinsicContentSize
        let resetSize = resetButton.intrinsicContentSize
        doneButton.frame = CGRect(x: w - doneSize.width, y: 0, width: doneSize.width, height: 22)
        resetButton.frame = CGRect(x: doneButton.frame.minX - 6 - resetSize.width, y: 0, width: resetSize.width, height: 22)

        let gap: CGFloat = 12
        let colW = floor((w - gap * 2) * 0.5)
        let noteH = noteHeight(forWidth: w)
        let footerY = bounds.height - 15 - noteH
        let colsTop: CGFloat = 32
        let colsH = max(80, footerY - 8 - colsTop)

        shownScrollView.frame = CGRect(x: 0, y: colsTop + 18, width: colW, height: max(60, colsH - 18))
        shownScrollView.fitDocument { _ in shownListView.totalHeight }

        let rightX = colW + gap * 2
        let rightW = max(80, w - rightX)
        addableScrollView.frame = CGRect(x: rightX, y: colsTop, width: rightW, height: colsH)
        addableScrollView.fitDocument { _ in addableListView.totalHeight }

        if let noteBarView {
            noteBarView.frame = CGRect(x: 0, y: bounds.height - noteH + 6, width: w, height: noteH - 6)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let headFont = KeelTypography.font(.headline, emphasized: true, tabularDigits: false)
        let subFont = KeelTypography.font(.subheadline, tabularDigits: false)

        KeelTypography.drawSingleLine(
            localizer.string("portfolio.chooser.title"),
            in: CGRect(x: 0, y: 1, width: max(0, resetButton.frame.minX - 8), height: 20),
            font: headFont,
            color: theme.glassInk,
            alignment: .left
        )

        KeelTypography.drawSingleLine(
            localizer.string("portfolio.chooser.shownInOrder"),
            in: CGRect(x: 0, y: 32, width: shownScrollView.frame.width, height: 15),
            font: subFont,
            color: theme.glassSecondaryInk,
            alignment: .left
        )

        // Vertical divider between left & right columns
        let sepX = shownScrollView.frame.maxX + 12
        let sep = NSBezierPath()
        sep.lineWidth = 0.75
        sep.move(to: CGPoint(x: sepX, y: 32))
        sep.line(to: CGPoint(x: sepX, y: addableScrollView.frame.maxY))
        theme.line.setStroke()
        sep.stroke()

        let noteH = noteHeight(forWidth: w)
        let footerY = bounds.height - 15 - noteH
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
private final class ShownColumnsDocumentView: KeelFlippedView, KeelThemeable {
    var rows: [PortfolioColumnChooserRowViewModel] {
        didSet { needsDisplay = true }
    }
    let reorderController: KeelReorderController
    var localizer: Localizer
    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }
    var onHideColumn: ((PortfolioColumnId) -> Void)?

    private var selectedIndex: Int = 1
    private var hoveredIndex: Int?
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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    var totalHeight: CGFloat {
        CGFloat(rows.count) * 27 + 2
    }

    func rowFrames() -> [CGRect] {
        rows.indices.map { idx in
            CGRect(x: 0, y: CGFloat(idx) * 27, width: bounds.width, height: 26)
        }
    }

    private func hideHitRect(for rowRect: CGRect) -> CGRect {
        CGRect(x: max(0, rowRect.maxX - 24), y: rowRect.minY + 3, width: 20, height: 20)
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
        let hit = rowFrames().firstIndex(where: { $0.contains(pt) })
        if hit != hoveredIndex {
            hoveredIndex = hit
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredIndex != nil {
            hoveredIndex = nil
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
        _ = reorderController.endPress(at: pt)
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
        }
        super.keyDown(with: event)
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
            if lifted {
                KeelDrawing.strokeRoundedRect(rect, radius: 5, lineWidth: 1.0, color: theme.accent)
            }

            if row.canHideAndMove {
                // 6-dot drag grip (`⋮⋮`)
                let gx = rect.minX + 8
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
                    in: CGRect(x: rect.minX + 24, y: rect.minY, width: max(0, rect.width - 28 - pinW), height: rect.height),
                    font: bodyFont,
                    color: theme.text,
                    alignment: .left
                )
                KeelTypography.drawSingleLine(
                    pinLabel,
                    in: CGRect(x: rect.maxX - 6 - pinW, y: rect.minY, width: pinW, height: rect.height),
                    font: subFont,
                    color: theme.muted,
                    alignment: .right
                )
            } else {
                KeelTypography.drawSingleLine(
                    row.label,
                    in: CGRect(x: rect.minX + 24, y: rect.minY, width: max(0, rect.width - 52), height: rect.height),
                    font: bodyFont,
                    color: theme.text,
                    alignment: .left
                )
                let xBox = hideHitRect(for: rect).insetBy(dx: 5, dy: 5)
                KeelDrawing.drawCross(in: xBox, radius: 3.0, lineWidth: 1.35, color: theme.muted)
            }
        }
    }
}

@MainActor
private final class AddableColumnsDocumentView: KeelFlippedView, KeelThemeable {
    var groups: [PortfolioColumnChooserGroupViewModel] {
        didSet {
            recomputeItems()
            needsDisplay = true
        }
    }
    var localizer: Localizer
    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }
    var onShowColumn: ((PortfolioColumnId) -> Void)?

    private enum Entry {
        case header(String, CGRect)
        case item(PortfolioColumnChooserAddItemViewModel, CGRect)
    }
    private var entries: [Entry] = []
    private var hoveredItemId: PortfolioColumnId?
    private var trackingAreaRef: NSTrackingArea?

    init(
        groups: [PortfolioColumnChooserGroupViewModel],
        localizer: Localizer,
        theme: KeelTheme
    ) {
        self.groups = groups
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        recomputeItems()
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
    }

    @discardableResult
    private func recomputeHeight(forWidth w: CGFloat) -> CGFloat {
        if groups.isEmpty { return 36 }
        var y: CGFloat = 0
        for (gIdx, grp) in groups.enumerated() {
            if gIdx > 0 { y += 6 }
            y += 16
            y += CGFloat(grp.items.count) * 27
        }
        return y + 2
    }

    private func recomputeItems() {
        entries.removeAll()
        let w = max(120, bounds.width)
        var y: CGFloat = 0
        for (gIdx, grp) in groups.enumerated() {
            if gIdx > 0 { y += 6 }
            let hRect = CGRect(x: 0, y: y, width: w, height: 15)
            entries.append(.header(grp.title, hRect))
            y += 16
            for item in grp.items {
                let r = CGRect(x: 0, y: y, width: w, height: 26)
                entries.append(.item(item, r))
                y += 27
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
            hoveredItemId = hit
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredItemId != nil {
            hoveredItemId = nil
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

        if groups.isEmpty {
            KeelTypography.drawSingleLine(
                localizer.string("portfolio.chooser.everyColumnShown"),
                in: CGRect(x: 0, y: 4, width: bounds.width, height: 20),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.glassSecondaryInk,
                alignment: .left
            )
            return
        }

        for entry in entries {
            switch entry {
            case .header(let title, let hRect):
                KeelTypography.drawSingleLine(title, in: hRect, font: subFont, color: theme.glassSecondaryInk, alignment: .left)
            case .item(let item, let rect):
                KeelDrawing.fillRoundedRect(rect, radius: 5, color: theme.panel)
                if hoveredItemId == item.id {
                    KeelDrawing.fillRoundedRect(rect, radius: 5, color: theme.hoverOverlay)
                }
                KeelTypography.drawSingleLine(
                    item.label,
                    in: CGRect(x: rect.minX + 8, y: rect.minY, width: max(0, rect.width - 34), height: rect.height),
                    font: bodyFont,
                    color: theme.text,
                    alignment: .left
                )
                // Crisp `+` glyph
                let cx = rect.maxX - 14
                let cy = rect.midY
                let plus = NSBezierPath()
                plus.lineWidth = 1.4
                plus.lineCapStyle = .round
                plus.move(to: CGPoint(x: cx - 3.6, y: cy))
                plus.line(to: CGPoint(x: cx + 3.6, y: cy))
                plus.move(to: CGPoint(x: cx, y: cy - 3.6))
                plus.line(to: CGPoint(x: cx, y: cy + 3.6))
                (hoveredItemId == item.id ? theme.text : theme.muted).setStroke()
                plus.stroke()
            }
        }
    }
}
