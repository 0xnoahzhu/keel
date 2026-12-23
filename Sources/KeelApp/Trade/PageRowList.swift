import AppKit
import KeelCore
import KeelUI

/// What a drawn row of a `PageRowList` needs to paint itself.
@MainActor
struct PageRowDrawing {
    /// The row's own box in the list; `place` measures from the leading edge of the list.
    let frame: CGRect
    let place: PageLeadingLayout
    let theme: KeelTheme
    /// The pointer inside the list while it is over this row.
    let pointer: CGPoint?
    /// The row is selected and the list has the keyboard: text stands on the accent color.
    let isOnTint: Bool

    var ink: NSColor { isOnTint ? theme.onTint : theme.text }
    var secondaryInk: NSColor { isOnTint ? theme.onTint : theme.muted }

    /// A box measured from the leading edge of the list and the top of the row.
    func box(x: CGFloat, y: CGFloat = 0, width: CGFloat, height: CGFloat? = nil) -> CGRect {
        CGRect(x: x, y: frame.minY + y, width: width, height: height ?? frame.height)
    }

    func hairlineBelow() {
        theme.line.setFill()
        CGRect(x: 0, y: frame.maxY - 0.5, width: place.width, height: 0.5).fill()
    }
}

/// A scrolling list of drawn rows (headlines, facts, activity) with hover, click, double click, right click, the arrow
/// keys and VoiceOver.
@MainActor
final class PageRowList: KeelFlippedView, KeelThemeable {
    struct Item {
        enum Highlight {
            /// Drawn as it is: headings and plain figures.
            case none
            /// Hover and selection behind the row, `10 pt` in from the sides.
            case row
        }

        let id: String
        let height: CGFloat
        var highlight: Highlight = .none
        var isSelected = false
        var toolTip = ""
        var label = ""
        /// Set for rows that do something when they are pressed.
        var isPressable = false
        let draw: (PageRowDrawing) -> Void
    }

    static let rowInset: CGFloat = 10

    var items: [Item] = [] {
        didSet {
            documentView.items = items
            needsLayout = true
        }
    }

    var theme: KeelTheme {
        didSet {
            documentView.theme = theme
            needsLayout = true
        }
    }

    /// A click with its place in the list, measured from the leading edge.
    var onPress: ((_ id: String, _ leadingX: CGFloat) -> Void)?
    var onOpen: ((String) -> Void)?
    var onMenu: ((_ id: String, _ rectInList: CGRect) -> Void)?
    /// `-1` for the row above and `1` for the row below the selected one.
    var onWalk: ((Int) -> Void)?
    /// Another width of the rows, also when a scroll bar comes or goes: heights that follow from it are worked out again.
    var onRowWidth: (() -> Void)?
    private var toldRowWidth: CGFloat = 0

    let scrollView = NSScrollView()
    private let documentView: PageRowsDocumentView

    init(accessibilityLabel: String, theme: KeelTheme) {
        self.theme = theme
        self.documentView = PageRowsDocumentView(theme: theme)
        super.init(frame: .zero)
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.documentView = documentView
        addSubview(scrollView)
        documentView.owner = self
        documentView.setAccessibilityElement(true)
        documentView.setAccessibilityRole(.list)
        documentView.setAccessibilityLabel(accessibilityLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var listLabel: String = "" {
        didSet { documentView.setAccessibilityLabel(listLabel) }
    }

    /// The width of the rows: a scroll bar may take a part of the list's.
    var rowWidth: CGFloat { scrollView.contentSize.width }

    /// The view that takes the keyboard.
    var keyboardView: NSView { documentView }

    /// Place of a row in this view, for menus and tests.
    func frame(ofItem id: String) -> CGRect? {
        layoutSubtreeIfNeeded()
        return documentView.frame(ofItem: id).map { convert($0, from: documentView) }
    }

    /// Presses the row under `point` (in this view), as a click does.
    func press(at point: CGPoint) {
        documentView.press(at: documentView.convert(point, from: self))
    }

    func open(at point: CGPoint) {
        documentView.open(at: documentView.convert(point, from: self))
    }

    func scrollToSelection() {
        guard let selected = items.first(where: \.isSelected), let rect = documentView.frame(ofItem: selected.id) else { return }
        documentView.scrollToVisible(rect.insetBy(dx: 0, dy: -4))
    }

    override func layout() {
        super.layout()
        scrollView.frame = bounds
        let height = items.reduce(8) { $0 + $1.height }
        scrollView.fitDocument { _ in height }
        documentView.needsDisplay = true
        if rowWidth != toldRowWidth {
            toldRowWidth = rowWidth
            onRowWidth?()
        }
    }
}

@MainActor
private final class PageRowsDocumentView: KeelFlippedView, KeelThemeable {
    weak var owner: PageRowList?

    var items: [PageRowList.Item] = [] {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    private var pointer: CGPoint?
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { items.contains { $0.isPressable } }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    private struct PlacedRow {
        let item: PageRowList.Item
        let rect: CGRect
    }

    private var placedRows: [PlacedRow] {
        var y: CGFloat = 0
        return items.map { item in
            defer { y += item.height }
            return PlacedRow(item: item, rect: CGRect(x: 0, y: y, width: bounds.width, height: item.height))
        }
    }

    func frame(ofItem id: String) -> CGRect? {
        placedRows.first { $0.item.id == id }?.rect
    }

    private func row(at point: CGPoint) -> PlacedRow? {
        placedRows.first { $0.rect.contains(point) }
    }

    // MARK: - Pointer and Keys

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
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        toolTip = row(at: point)?.item.toolTip
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        pointer = nil
        toolTip = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        takeKeyboard()
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 {
            open(at: point)
        } else {
            press(at: point)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let owner, let hit = row(at: point), hit.item.isPressable else { return }
        owner.onMenu?(hit.item.id, owner.convert(CGRect(x: point.x, y: point.y, width: 1, height: 1), from: self))
    }

    func press(at point: CGPoint) {
        guard let hit = row(at: point), hit.item.isPressable else { return }
        let place = PageLeadingLayout(width: bounds.width, theme: theme)
        owner?.onPress?(hit.item.id, place.isMirrored ? bounds.width - point.x : point.x)
    }

    func open(at point: CGPoint) {
        guard let hit = row(at: point), hit.item.isPressable else { return }
        owner?.onOpen?(hit.item.id)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 126:
            owner?.onWalk?(-1)
        case 125:
            owner?.onWalk?(1)
        case 36, 76:
            if let selected = items.first(where: { $0.isSelected && $0.isPressable }) {
                owner?.onOpen?(selected.id)
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityChildren() -> [Any]? {
        var children: [PageAccessibilityElement] = []
        for placed in placedRows where !placed.item.label.isEmpty {
            let id = placed.item.id
            let press: @MainActor () -> Void = { [weak self] in
                self?.owner?.onPress?(id, .greatestFiniteMagnitude)
            }
            children.append(PageAccessibilityElement.make(
                label: placed.item.label,
                rect: placed.rect,
                in: self,
                isSelected: placed.item.isSelected,
                onPress: placed.item.isPressable ? press : nil
            ))
        }
        return children
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let place = PageLeadingLayout(width: bounds.width, theme: theme)
        let hasKeyboard = window?.firstResponder === self
        for placed in placedRows where placed.rect.intersects(dirtyRect) {
            let item = placed.item
            let rect = placed.rect
            let isHovered = pointer.map { rect.contains($0) } ?? false
            if item.highlight == .row {
                let box = rect.insetBy(dx: PageRowList.rowInset, dy: 0)
                if item.isSelected {
                    KeelDrawing.fillRoundedRect(
                        box,
                        radius: KeelMetrics.rowCornerRadius,
                        color: hasKeyboard ? theme.selectedRowFocused : theme.selectedRowOverlay
                    )
                } else if isHovered {
                    KeelDrawing.fillRoundedRect(box, radius: KeelMetrics.rowCornerRadius, color: theme.hoverOverlay)
                }
            }
            item.draw(PageRowDrawing(
                frame: rect,
                place: place,
                theme: theme,
                pointer: isHovered ? pointer : nil,
                isOnTint: item.highlight == .row && item.isSelected && hasKeyboard
            ))
        }
    }
}
