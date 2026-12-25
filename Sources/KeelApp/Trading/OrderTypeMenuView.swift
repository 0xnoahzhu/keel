import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Flat 6-group (`Basic`, `Stops`, `Trailing`, `If Touched`, `Open and Close`, `Pegged`) Liquid Glass order-type menu
/// (`ORDER-TYPES.md`, `ORDER-WINDOW-TYPES.md` §1, `ticket-order-type-menu-dark.png`, `PLAN.md` A06).
///
/// Renders all 18 order-type entries in one unclipped menu without submenus:
/// - Checkmark beside the active type.
/// - Dimmed inert entries for types that do not fit the contract, session, time in force, or attached bracket;
///   hovering or pressing a dimmed entry surfaces its localized refusal reason without closing the menu.
/// - Arrow-key navigation (`↑` / `↓`) skips headers, separators, and dimmed entries.
/// - 1-second type-select prefix buffer (`handleTypeSelect(characters:at:)`) jumps to the first enabled matching type.
@MainActor
public final class OrderTypeMenuView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    public enum Row: Sendable, Hashable {
        case separator
        case header(OrderMenuGroup, String)
        case entry(TicketTypeEntry)
    }

    private static let verticalPadding = KeelMetrics.menuPadding
    private static let headerHeight = KeelMetrics.menuHeaderHeight
    private static let itemHeight = KeelMetrics.menuItemHeight
    private static let separatorHeight = KeelMetrics.menuSeparatorHeight
    /// Where the names of the groups and of the types begin, and what stays free after them.
    fileprivate static let headerInset: CGFloat = 17
    fileprivate static let titleInset: CGFloat = 31
    fileprivate static let trailingInset: CGFloat = 17

    public private(set) var groups: [TicketTypeGroup] = []
    public private(set) var rows: [Row] = []

    /// Currently highlighted row index inside `rows` (`nil` when none or hovering an inert item).
    public var highlightedRowIndex: Int? {
        didSet {
            if oldValue != highlightedRowIndex {
                needsDisplay = true
                speakHighlight()
            }
        }
    }

    /// Currently hovered row index inside `rows` (including dimmed rows so their refusal tooltip can be shown).
    public private(set) var hoveredRowIndex: Int?

    public var theme: KeelTheme {
        didSet {
            reasonTooltipView.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Invoked when an enabled entry is chosen (closes menu and applies type).
    public var onSelectType: ((OrderMenuEntryId) -> Void)?
    /// Invoked when a dimmed entry is clicked (keeps menu open and records the refusal reason on the ticket).
    public var onPressDisabledType: ((OrderMenuEntryId, String) -> Void)?
    /// Invoked when the user presses `Esc` or clicks outside the menu card.
    public var onDismiss: (() -> Void)?

    private let surface = KeelLayerSurfaceView(kind: .menu, theme: .default)
    private let menuCardView = OrderTypeMenuCardView()
    private let reasonTooltipView: KeelTooltipView
    private var trackingAreaRef: NSTrackingArea?
    private var typeSelectBuffer: String = ""
    private var lastTypeSelectTimestamp: TimeInterval = -10

    public init(
        groups: [TicketTypeGroup] = [],
        highlightedType: OrderMenuEntryId? = nil,
        theme: KeelTheme = .default
    ) {
        self.theme = theme
        self.reasonTooltipView = KeelTooltipView(text: "", theme: theme)
        super.init(frame: .zero)
        reasonTooltipView.isHidden = true
        addSubview(surface)
        addSubview(menuCardView)
        addSubview(reasonTooltipView)
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)

        menuCardView.owner = self
        KeelPressEnd.watch(self) { [weak self] clearHover in
            if clearHover { self?.handleCardHoverExit() }
        }
        configure(groups: groups, highlightedType: highlightedType)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    // MARK: - Configuration & Placement

    public func configure(
        groups: [TicketTypeGroup],
        highlightedType: OrderMenuEntryId? = nil,
        accessibilityTitle: String? = nil
    ) {
        self.groups = groups
        var built: [Row] = []
        for (groupIdx, group) in groups.enumerated() where !group.entries.isEmpty {
            if groupIdx > 0 {
                built.append(.separator)
            }
            built.append(.header(group.id, group.title))
            for entry in group.entries {
                built.append(.entry(entry))
            }
        }
        if rows != built { spokenRows = nil }
        self.rows = built

        if let highlightedType,
           let explicitIdx = built.firstIndex(where: {
               if case .entry(let e) = $0 { return e.id == highlightedType && e.isEnabled }
               return false
           }) {
            highlightedRowIndex = explicitIdx
        } else {
            // Nothing is highlighted until the pointer or a key does it: the check mark shows the chosen type.
            highlightedRowIndex = nil
        }

        if let accessibilityTitle, !accessibilityTitle.isEmpty {
            setAccessibilityLabel(accessibilityTitle)
        }
        menuCardView.needsDisplay = true
        needsLayout = true
        needsDisplay = true
    }

    /// Preferred size of the Liquid Glass menu card holding all 6 groups and 18 order types.
    public var preferredMenuSize: CGSize {
        let itemFont = KeelTypography.font(.body)
        let headFont = KeelTypography.font(.subheadline, emphasized: true)
        var maxWidth: CGFloat = 0
        var totalHeight: CGFloat = Self.verticalPadding * 2

        for row in rows {
            switch row {
            case .separator:
                totalHeight += Self.separatorHeight
            case .header(_, let title):
                totalHeight += Self.headerHeight
                let w = Self.headerInset + KeelTypography.measureSingleLine(title, font: headFont).width + Self.trailingInset
                maxWidth = max(maxWidth, w)
            case .entry(let entry):
                totalHeight += Self.itemHeight
                let w = Self.titleInset + KeelTypography.measureSingleLine(entry.title, font: itemFont).width + Self.trailingInset
                maxWidth = max(maxWidth, w)
            }
        }
        return CGSize(width: ceil(maxWidth), height: ceil(totalHeight))
    }

    /// Frame of the glass menu card inside this full-window overlay view.
    public var menuCardFrame: CGRect {
        menuCardView.frame
    }

    /// Lays the menu over the pop-up button at `anchorRect`, so that the chosen type stands on it, and keeps all 18 types inside
    /// `windowBounds`.
    public func place(anchorRect: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        let size = preferredMenuSize
        let margin: CGFloat = 8

        let preferredX: CGFloat
        preferredX = anchorRect.minX - 8
        let clampedX = min(
            max(margin, preferredX.rounded()),
            max(margin, windowBounds.width - size.width - margin)
        )

        let chosen = zip(rows, rowRects(width: size.width)).first { row, _ in
            if case .entry(let entry) = row { return entry.isSelected }
            return false
        }?.1
        let idealY = anchorRect.midY - (chosen?.midY ?? size.height / 2)
        let clampedY = min(
            max(KeelMetrics.menuBarHeight + 4, idealY.rounded()),
            max(margin, windowBounds.height - size.height - margin)
        )

        menuCardView.frame = CGRect(x: clampedX, y: clampedY, width: size.width, height: size.height)
        surface.place(in: bounds, card: menuCardView.frame, radius: KeelMetrics.menuCornerRadius, theme: theme)
        updateReasonTooltipPlacement()
        menuCardView.needsDisplay = true
        needsDisplay = true
    }

    // MARK: - VoiceOver

    private var spokenRows: [(row: Int, element: KeelChoiceElement)]?

    /// The rows are drawn; VoiceOver gets one element for each group and each type: its name, its tick and why it is dimmed.
    override public func accessibilityChildren() -> [Any]? { speakableRows().map(\.element) }

    override public func accessibilitySelectedChildren() -> [Any]? {
        speakableRows().filter { $0.row == highlightedRowIndex }.map(\.element)
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? OrderTypeMenuView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    public func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        speakableRows().first { $0.element.accessibilityFrame().contains(screenPoint) }?.element
    }

    override public func scrollWheel(with event: NSEvent) {
        // Swallow scroll events so scrolling over the order-type menu never scrolls the Order Form underneath.
    }

    private func speakableRows() -> [(row: Int, element: KeelChoiceElement)] {
        let rects = rowRectsInCard()
        if let spokenRows {
            for (row, element) in spokenRows { element.place(at: rects[row], in: menuCardView) }
            return spokenRows
        }
        let made = rows.indices.compactMap { idx -> (row: Int, element: KeelChoiceElement)? in
            let element: KeelChoiceElement
            switch rows[idx] {
            case .separator:
                return nil
            case .header(_, let title):
                element = KeelChoiceElement.text(title, rect: rects[idx], in: menuCardView)
            case .entry(let entry):
                element = KeelChoiceElement.make(
                    label: entry.title, help: entry.disabledReason, role: .menuItem, rect: rects[idx], in: menuCardView,
                    isSelected: entry.isSelected, isEnabled: entry.isEnabled,
                    onPress: { [weak self] in _ = self?.activateRow(at: idx, entry: entry) }
                )
            }
            element.setAccessibilityParent(self)
            return (idx, element)
        }
        spokenRows = made
        return made
    }

    /// Tells VoiceOver where the arrow keys have gone.
    private func speakHighlight() {
        guard NSWorkspace.shared.isVoiceOverEnabled,
              let element = speakableRows().first(where: { $0.row == highlightedRowIndex })?.element else { return }
        NSAccessibility.post(element: element, notification: .focusedUIElementChanged)
    }

    // MARK: - Inspection & Programmatic Helpers (for Unit & Accessibility Testing)

    public var allEntries: [TicketTypeEntry] {
        rows.compactMap { row in
            if case .entry(let e) = row { return e }
            return nil
        }
    }

    public var enabledEntries: [TicketTypeEntry] {
        allEntries.filter(\.isEnabled)
    }

    public var highlightedEntry: TicketTypeEntry? {
        guard let idx = highlightedRowIndex,
              rows.indices.contains(idx),
              case .entry(let entry) = rows[idx] else {
            return nil
        }
        return entry
    }

    public func setHighlightedType(_ id: OrderMenuEntryId?) {
        guard let id else {
            highlightedRowIndex = nil
            menuCardView.needsDisplay = true
            return
        }
        if let idx = rows.firstIndex(where: {
            if case .entry(let e) = $0 { return e.id == id && e.isEnabled }
            return false
        }) {
            highlightedRowIndex = idx
            menuCardView.needsDisplay = true
        }
    }

    /// Resets the 1-second type-select prefix buffer.
    public func resetTypeSelect() {
        typeSelectBuffer = ""
        lastTypeSelectTimestamp = -10
    }

    /// Processes typed characters using the 1-second prefix rule (`ORDER-WINDOW-TYPES.md` §1.2), moving the highlight
    /// to the first enabled order type whose localized or canonical title begins with the accumulated prefix.
    @discardableResult
    public func handleTypeSelect(characters: String, at timestamp: TimeInterval) -> OrderMenuEntryId? {
        let cleaned = characters.trimmingCharacters(in: .controlCharacters)
        guard !cleaned.isEmpty else { return nil }
        if timestamp - lastTypeSelectTimestamp > 1.0 {
            typeSelectBuffer = ""
        }
        lastTypeSelectTimestamp = timestamp
        typeSelectBuffer += cleaned.lowercased()

        for (idx, row) in rows.enumerated() {
            guard case .entry(let entry) = row, entry.isEnabled else { continue }
            let canonical = entry.id.entry.label.lowercased()
            if entry.title.lowercased().hasPrefix(typeSelectBuffer) || canonical.hasPrefix(typeSelectBuffer) {
                highlightedRowIndex = idx
                reasonTooltipView.isHidden = true
                menuCardView.needsDisplay = true
                return entry.id
            }
        }
        return nil
    }

    /// Whether a space goes on with the name that is being typed, as in "stop limit", instead of choosing the highlighted type.
    func isTypingName(at timestamp: TimeInterval) -> Bool {
        guard !typeSelectBuffer.isEmpty, timestamp - lastTypeSelectTimestamp <= 1.0 else { return false }
        let next = typeSelectBuffer + " "
        return rows.contains { row in
            guard case .entry(let entry) = row, entry.isEnabled else { return false }
            return entry.title.lowercased().hasPrefix(next) || entry.id.entry.label.lowercased().hasPrefix(next)
        }
    }

    /// Clicks/activates an entry by `OrderMenuEntryId` (selecting it if enabled, or surfacing its refusal reason if dimmed).
    @discardableResult
    public func activateEntry(_ id: OrderMenuEntryId) -> Bool {
        guard let idx = rows.firstIndex(where: {
            if case .entry(let e) = $0 { return e.id == id }
            return false
        }), case .entry(let entry) = rows[idx] else {
            return false
        }
        return activateRow(at: idx, entry: entry)
    }

    // MARK: - Row Geometry & Interaction

    fileprivate func rowRectsInCard() -> [CGRect] { rowRects(width: menuCardView.bounds.width) }

    private func rowRects(width: CGFloat) -> [CGRect] {
        var y = Self.verticalPadding
        var rects: [CGRect] = []
        rects.reserveCapacity(rows.count)
        for row in rows {
            let h: CGFloat
            switch row {
            case .separator: h = Self.separatorHeight
            case .header: h = Self.headerHeight
            case .entry: h = Self.itemHeight
            }
            rects.append(CGRect(x: 0, y: y, width: width, height: h))
            y += h
        }
        return rects
    }

    fileprivate func handleCardHover(at cardPoint: CGPoint) {
        let rects = rowRectsInCard()
        guard let idx = rects.firstIndex(where: { $0.contains(cardPoint) }) else {
            hoveredRowIndex = nil
            reasonTooltipView.isHidden = true
            menuCardView.toolTip = nil
            return
        }
        hoveredRowIndex = idx
        if case .entry(let entry) = rows[idx] {
            if entry.isEnabled {
                highlightedRowIndex = idx
                menuCardView.toolTip = nil
                reasonTooltipView.isHidden = true
            } else {
                highlightedRowIndex = nil
                menuCardView.toolTip = entry.disabledReason
                showReasonTooltip(entry.disabledReason, forRowRect: rects[idx])
            }
        } else {
            menuCardView.toolTip = nil
            reasonTooltipView.isHidden = true
        }
        menuCardView.needsDisplay = true
    }

    fileprivate func handleCardHoverExit() {
        hoveredRowIndex = nil
        highlightedRowIndex = nil
        menuCardView.toolTip = nil
        reasonTooltipView.isHidden = true
        menuCardView.needsDisplay = true
    }

    @discardableResult
    fileprivate func handleCardClick(at cardPoint: CGPoint) -> Bool {
        let rects = rowRectsInCard()
        guard let idx = rects.firstIndex(where: { $0.contains(cardPoint) }),
              case .entry(let entry) = rows[idx] else {
            return false
        }
        return activateRow(at: idx, entry: entry)
    }

    private func activateRow(at index: Int, entry: TicketTypeEntry) -> Bool {
        let rects = rowRectsInCard()
        if entry.isEnabled {
            highlightedRowIndex = index
            reasonTooltipView.isHidden = true
            onSelectType?(entry.id)
            return true
        } else {
            let reason = entry.disabledReason ?? ""
            if index < rects.count {
                showReasonTooltip(reason, forRowRect: rects[index])
            }
            onPressDisabledType?(entry.id, reason)
            return false
        }
    }

    private func showReasonTooltip(_ reason: String?, forRowRect rowRect: CGRect) {
        guard let reason, !reason.isEmpty else {
            reasonTooltipView.isHidden = true
            return
        }
        reasonTooltipView.text = reason
        let anchorInOverlay = rowRect.offsetBy(dx: menuCardView.frame.minX, dy: menuCardView.frame.minY)
        let size = reasonTooltipView.measuredSize(maxWidth: 280)
        let preferredSide: KeelPopoverSide = .right
        let placed = KeelPlacement.place(
            anchor: anchorInOverlay,
            size: size,
            preferredSide: preferredSide,
            alignment: .center,
            gap: 8,
            bounds: bounds.insetBy(dx: 8, dy: 8)
        )
        reasonTooltipView.frame = placed.frame
        reasonTooltipView.isHidden = false
        reasonTooltipView.needsDisplay = true
    }

    private func updateReasonTooltipPlacement() {
        guard !reasonTooltipView.isHidden,
              let idx = hoveredRowIndex,
              rows.indices.contains(idx),
              case .entry(let entry) = rows[idx],
              !entry.isEnabled else {
            return
        }
        let rects = rowRectsInCard()
        if idx < rects.count {
            showReasonTooltip(entry.disabledReason, forRowRect: rects[idx])
        }
    }

    // MARK: - Mouse & Keyboard Handling

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !menuCardView.frame.contains(pt) {
            onDismiss?()
        }
    }

    public func moveHighlight(delta: Int) {
        guard !rows.isEmpty, delta != 0 else { return }
        let stepDir = delta > 0 ? 1 : -1
        // Opened with the mouse, the arrows start from the chosen type.
        let chosen = rows.firstIndex { row in
            if case .entry(let entry) = row { return entry.isSelected }
            return false
        }
        let start = highlightedRowIndex ?? chosen ?? (stepDir > 0 ? -1 : rows.count)
        for offset in 1...rows.count {
            let candidate = (start + stepDir * offset + rows.count * 2) % rows.count
            if case .entry(let entry) = rows[candidate], entry.isEnabled {
                highlightedRowIndex = candidate
                reasonTooltipView.isHidden = true
                menuCardView.needsDisplay = true
                return
            }
        }
    }

    @discardableResult
    public func handleKeyDown(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags = [],
        characters: String? = nil,
        timestamp: TimeInterval = 0
    ) -> Bool {
        switch keyCode {
        case 53: // Escape
            onDismiss?()
            return true
        case 125: // Down arrow
            moveHighlight(delta: 1)
            return true
        case 126: // Up arrow
            moveHighlight(delta: -1)
            return true
        case 49 where isTypingName(at: timestamp): // the space in "Stop Limit"
            _ = handleTypeSelect(characters: " ", at: timestamp)
            return true
        case 36, 76, 49: // Return, Enter, or Space
            if let entry = highlightedEntry, entry.isEnabled {
                onSelectType?(entry.id)
            }
            return true
        default:
            if let characters,
               !characters.isEmpty,
               modifiers.intersection([.command, .control, .option]).isEmpty {
                _ = handleTypeSelect(characters: characters, at: timestamp)
                return true
            }
            return false
        }
    }

    override public func keyDown(with event: NSEvent) {
        if handleKeyDown(
            keyCode: event.keyCode,
            modifiers: event.modifierFlags,
            characters: event.charactersIgnoringModifiers,
            timestamp: event.timestamp
        ) {
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - Internal Menu Card Surface View

@MainActor
private final class OrderTypeMenuCardView: KeelFlippedView {
    weak var owner: OrderTypeMenuView?
    private var trackingAreaRef: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = NSTrackingArea(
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
        owner?.handleCardHover(at: pt)
    }

    override func mouseExited(with event: NSEvent) {
        owner?.handleCardHoverExit()
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        _ = owner?.handleCardClick(at: pt)
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? OrderTypeMenuCardView)?.owner?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        var activeTheme = owner.theme
        activeTheme.isWindowInactive = false

        let headFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        let itemFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let rects = owner.rowRectsInCard()

        for (idx, row) in owner.rows.enumerated() where idx < rects.count {
            let r = rects[idx]
            switch row {
            case .separator:
                activeTheme.menuSeparator.setFill()
                CGRect(x: 30, y: floor(r.midY), width: max(0, rect.width - 46), height: 1).fill()

            case .header(_, let title):
                let hRect = CGRect(
                    x: OrderTypeMenuView.headerInset, y: r.minY + 2, width: max(0, rect.width - OrderTypeMenuView.headerInset * 2), height: r.height
                )
                KeelTypography.drawSingleLine(
                    title,
                    in: hRect,
                    font: headFont,
                    color: activeTheme.muted,
                    alignment: .left
                )

            case .entry(let entry):
                let isHighlighted = (owner.highlightedRowIndex == idx && entry.isEnabled)
                if isHighlighted {
                    let hiRect = r.insetBy(dx: KeelMetrics.menuPadding, dy: 0)
                    KeelDrawing.fillRoundedRect(hiRect, radius: KeelMetrics.menuHighlightRadius, color: activeTheme.tint)
                }

                let fg: NSColor
                if !entry.isEnabled {
                    fg = activeTheme.glassSecondaryInk.withAlphaComponent(0.42)
                } else if isHighlighted {
                    fg = activeTheme.onTint
                } else {
                    fg = activeTheme.glassInk
                }

                if entry.isSelected {
                    let checkX: CGFloat = 15
                    let checkRect = CGRect(x: checkX, y: r.midY - 5, width: 10.5, height: 10.5)
                    KeelDrawing.drawCheckmark(in: checkRect, lineWidth: 1.65, color: fg)
                }

                let titleX = OrderTypeMenuView.titleInset
                let titleW = max(0, rect.width - OrderTypeMenuView.titleInset - OrderTypeMenuView.trailingInset + 2)
                let titleRect = CGRect(x: titleX, y: r.minY, width: titleW, height: r.height)
                KeelTypography.drawSingleLine(
                    entry.title,
                    in: titleRect,
                    font: itemFont,
                    color: fg,
                    alignment: .left
                )
            }
        }
    }
}
