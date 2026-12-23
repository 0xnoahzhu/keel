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
public final class OrderTypeMenuView: KeelFlippedView, KeelThemeable {
    public enum Row: Sendable, Hashable {
        case separator
        case header(OrderMenuGroup, String)
        case entry(TicketTypeEntry)
    }

    public static let minimumMenuWidth: CGFloat = 212
    private static let verticalPadding: CGFloat = 6
    private static let headerHeight: CGFloat = 19
    private static let itemHeight: CGFloat = 23
    private static let separatorHeight: CGFloat = 9

    public private(set) var groups: [TicketTypeGroup] = []
    public private(set) var rows: [Row] = []

    /// Currently highlighted row index inside `rows` (`nil` when none or hovering an inert item).
    public var highlightedRowIndex: Int? {
        didSet {
            if oldValue != highlightedRowIndex {
                needsDisplay = true
            }
        }
    }

    /// Currently hovered row index inside `rows` (including dimmed rows so their refusal tooltip can be shown).
    public private(set) var hoveredRowIndex: Int?

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            reasonTooltipView.theme = theme
            needsDisplay = true
        }
    }

    /// Invoked when an enabled entry is chosen (closes menu and applies type).
    public var onSelectType: ((OrderMenuEntryId) -> Void)?
    /// Invoked when a dimmed entry is clicked (keeps menu open and records the refusal reason on the ticket).
    public var onPressDisabledType: ((OrderMenuEntryId, String) -> Void)?
    /// Invoked when the user presses `Esc` or clicks outside the menu card.
    public var onDismiss: (() -> Void)?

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
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        reasonTooltipView.isHidden = true
        addSubview(menuCardView)
        addSubview(reasonTooltipView)
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)

        menuCardView.owner = self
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
        self.rows = built

        if let highlightedType,
           let explicitIdx = built.firstIndex(where: {
               if case .entry(let e) = $0 { return e.id == highlightedType && e.isEnabled }
               return false
           }) {
            highlightedRowIndex = explicitIdx
        } else if let currentIdx = highlightedRowIndex,
                  built.indices.contains(currentIdx),
                  case .entry(let existing) = built[currentIdx],
                  existing.isEnabled {
            highlightedRowIndex = currentIdx
        } else {
            highlightedRowIndex = built.firstIndex(where: {
                if case .entry(let e) = $0 { return e.isSelected && e.isEnabled }
                return false
            })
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
        var maxWidth: CGFloat = Self.minimumMenuWidth
        var totalHeight: CGFloat = Self.verticalPadding * 2

        for row in rows {
            switch row {
            case .separator:
                totalHeight += Self.separatorHeight
            case .header(_, let title):
                totalHeight += Self.headerHeight
                let w = 14 + KeelTypography.measureSingleLine(title, font: headFont).width + 18
                maxWidth = max(maxWidth, w)
            case .entry(let entry):
                totalHeight += Self.itemHeight
                let w = 28 + KeelTypography.measureSingleLine(entry.title, font: itemFont).width + 18
                maxWidth = max(maxWidth, w)
            }
        }
        return CGSize(width: ceil(maxWidth), height: ceil(totalHeight))
    }

    /// Frame of the glass menu card inside this full-window overlay view.
    public var menuCardFrame: CGRect {
        menuCardView.frame
    }

    /// Positions the menu card aligned with `anchorRect` (in window coordinates) while keeping all 18 items inside `windowBounds`.
    public func place(anchorRect: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        let size = preferredMenuSize
        let margin: CGFloat = 8

        let preferredX: CGFloat
        if theme.layoutDirection == .rightToLeft {
            preferredX = anchorRect.maxX - size.width
        } else {
            preferredX = anchorRect.minX
        }
        let clampedX = min(
            max(margin, preferredX.rounded()),
            max(margin, windowBounds.width - size.width - margin)
        )

        // Align near the pop-up button while clamping bottom edge inside `windowBounds` (`ticket-order-type-menu-dark.png`).
        let idealY = anchorRect.minY - 56
        let clampedY = min(
            max(KeelMetrics.menuBarHeight + 4, idealY.rounded()),
            max(margin, windowBounds.height - size.height - margin)
        )

        menuCardView.frame = CGRect(x: clampedX, y: clampedY, width: size.width, height: size.height)
        updateReasonTooltipPlacement()
        menuCardView.needsDisplay = true
        needsDisplay = true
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

    fileprivate func rowRectsInCard() -> [CGRect] {
        var y = Self.verticalPadding
        let width = menuCardView.bounds.width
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
        let preferredSide: KeelPopoverSide = (theme.layoutDirection == .rightToLeft) ? .left : .right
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
        let start = highlightedRowIndex ?? (stepDir > 0 ? -1 : rows.count)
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

    override func draw(_ dirtyRect: NSRect) {
        guard let owner else { return }
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        var activeTheme = owner.theme
        activeTheme.isWindowInactive = false

        let radius = KeelMetrics.menuCornerRadius
        let isOffscreen = (window == nil || OffscreenRenderer.isRenderingOffscreen || activeTheme.reduceTransparency)
        let bg = activeTheme.glassFill(for: .menu, isOffscreen: isOffscreen)

        KeelDrawing.fillRoundedRect(rect, radius: radius, color: bg)
        KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: activeTheme.glassBorderRing)

        let isRTL = (activeTheme.layoutDirection == .rightToLeft)
        let align: NSTextAlignment = isRTL ? .right : .left
        let headFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        let itemFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let rects = owner.rowRectsInCard()

        for (idx, row) in owner.rows.enumerated() where idx < rects.count {
            let r = rects[idx]
            switch row {
            case .separator:
                let path = NSBezierPath()
                path.lineWidth = 1.0
                path.move(to: CGPoint(x: 12, y: r.midY))
                path.line(to: CGPoint(x: rect.width - 12, y: r.midY))
                activeTheme.separator.setStroke()
                path.stroke()

            case .header(_, let title):
                let hRect = CGRect(x: 14, y: r.minY + 1, width: max(0, rect.width - 28), height: r.height - 1)
                KeelTypography.drawSingleLine(
                    title,
                    in: hRect,
                    font: headFont,
                    color: activeTheme.muted,
                    alignment: align
                )

            case .entry(let entry):
                let isHighlighted = (owner.highlightedRowIndex == idx && entry.isEnabled)
                if isHighlighted {
                    let hiRect = r.insetBy(dx: 5, dy: 0.5)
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
                    let checkX: CGFloat = isRTL ? (rect.width - 23) : 13.5
                    let checkRect = CGRect(x: checkX, y: r.midY - 4.5, width: 9.5, height: 9.5)
                    KeelDrawing.drawCheckmark(in: checkRect, lineWidth: 1.65, color: fg)
                }

                let titleX: CGFloat = isRTL ? 14 : 28
                let titleW = max(0, rect.width - 42)
                let titleRect = CGRect(x: titleX, y: r.minY, width: titleW, height: r.height)
                KeelTypography.drawSingleLine(
                    entry.title,
                    in: titleRect,
                    font: itemFont,
                    color: fg,
                    alignment: align
                )
            }
        }
    }
}
