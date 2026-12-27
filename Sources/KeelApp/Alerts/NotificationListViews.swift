import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

// MARK: - Links

/// A short text in the accent color that does something when it is clicked.
@MainActor
final class AlertsLinkView: AlertsSurfaceView {
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            setAccessibilityLabel(text)
            needsDisplay = true
        }
    }

    var onPress: (() -> Void)?
    /// Optional pointer-guard gate from a containing `KeelPointerGuard` surface (`PLAN.md` A182).
    var pointerGate: KeelPointerControlGate?
    private let size: CGFloat
    private var font: NSFont { KeelTypography.systemFont(ofSize: size, weight: .regular, tabularDigits: true) }
    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    private var isTrackingPress = false

    init(size: CGFloat, theme: KeelTheme) {
        self.size = size
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.link)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            self?.cancelActivePointerInteraction(clearHover: clearHover)
        }
    }

    func cancelActivePointerInteraction(clearHover: Bool = false) {
        isTrackingPress = false
        isPressed = false
        if clearHover { isHovered = false }
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: text.isEmpty ? 0 : KeelTypography.measureSingleLine(text, font: font).width + 1, height: 20)
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) {
        if let pointerGate, !pointerGate.allowsHover(event.locationInWindow) { return }
        isHovered = true
        if isTrackingPress { isPressed = true }
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        if isTrackingPress { isPressed = false }
    }

    override func mouseDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control), !isHiddenOrHasHiddenAncestor else { return }
        if let pointerGate, !pointerGate.beginPress(event.locationInWindow) { return }
        isTrackingPress = true
        isHovered = true
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTrackingPress else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pointerGate?.dragPress(inside)
        isHovered = inside
        isPressed = inside
    }

    override func mouseUp(with event: NSEvent) {
        guard isTrackingPress else { return }
        isTrackingPress = false
        isPressed = false
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let exposed = KeelPointer.isExposedAt(event.locationInWindow, in: self)
        let mayAct: Bool
        if let pointerGate {
            mayAct = pointerGate.endPress(event.locationInWindow, inside, exposed)
        } else {
            mayAct = inside && exposed
        }
        isHovered = inside && (pointerGate?.allowsHover(event.locationInWindow) ?? true)
        if mayAct {
            onPress?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            text,
            in: bounds,
            font: font,
            color: theme.accentInk,
            alignment: .left,
            lineBreakMode: .byClipping
        )
        guard isHovered else { return }
        let baseline = bounds.midY + font.capHeight * 0.5 + 2
        hairline(from: CGPoint(x: 0, y: baseline), to: CGPoint(x: bounds.width - 1, y: baseline), color: theme.accentInk, width: 0.75)
    }
}

// MARK: - Glyph of a Kind

/// The round sign in front of a notification: a tick for a fill, a bell for an alert, a warning sign for an option at risk.
enum NotificationGlyph {
    static let size: CGFloat = 24

    static func symbolName(_ kind: NotificationKind) -> String {
        switch kind {
        case .fill: return "checkmark"
        case .order: return "list.bullet"
        case .reject: return "xmark.octagon"
        case .priceAlert: return "bell"
        case .optionRisk: return "exclamationmark.triangle"
        case .connection: return "wifi.slash"
        case .system: return "arrow.clockwise"
        }
    }

    @MainActor
    static func ink(_ kind: NotificationKind, theme: KeelTheme) -> NSColor {
        switch kind {
        case .fill: return theme.baseGreen
        case .reject: return theme.danger
        case .optionRisk, .connection: return theme.warningFill
        case .priceAlert, .order: return theme.accent
        case .system: return theme.muted
        }
    }

    @MainActor
    static func draw(_ kind: NotificationKind, in rect: CGRect, theme: KeelTheme) {
        let ground = kind == .reject ? theme.dangerSoft : theme.controlSubtleFill
        KeelDrawing.fillRoundedRect(rect, radius: rect.width * 0.5, color: ground)
        let box = rect.insetBy(dx: 5.5, dy: 5.5), color = ink(kind, theme: theme)
        if kind == .connection {
            drawNoConnection(in: box, color: color)
        } else {
            KeelDrawing.drawSymbol(named: symbolName(kind), in: box, pointSize: pointSize(kind), weight: .regular, color: color)
        }
    }

    /// The tick and the bell of Apple are larger in their box than the other signs.
    private static func pointSize(_ kind: NotificationKind) -> CGFloat {
        switch kind {
        case .fill: 9
        case .priceAlert: 10
        default: 11
        }
    }

    /// Three thin waves with a line through them (`k-wifi-off`): the arcs of Apple's sign run together at this size.
    @MainActor
    private static func drawNoConnection(in rect: CGRect, color: NSColor) {
        let unit = rect.width / 20
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
        let sign = NSBezierPath()
        for (radius, from, to) in [(8.5, 216, 240), (8.5, 256, 324), (4.75, 216, 253), (4.75, 293, 324)] as [(CGFloat, CGFloat, CGFloat)] {
            for step in 0...8 {
                let angle = (from + (to - from) * CGFloat(step) / 8) * .pi / 180
                let place = point(10 + radius * cos(angle), 16.25 + radius * sin(angle))
                if step == 0 { sign.move(to: place) } else { sign.line(to: place) }
            }
        }
        sign.move(to: point(3.25, 3.25))
        sign.line(to: point(16.75, 16.75))
        sign.lineWidth = 1.5 * unit
        sign.lineCapStyle = .round
        sign.lineJoinStyle = .round
        color.setStroke()
        sign.stroke()
        color.setFill()
        NSBezierPath(ovalIn: CGRect(origin: point(8.75, 15), size: CGSize(width: 2.5 * unit, height: 2.5 * unit))).fill()
    }
}

/// The same sign as a view of its own, for the reading column.
@MainActor
final class NotificationGlyphView: AlertsSurfaceView {
    var kind = NotificationKind.system { didSet { needsDisplay = true } }

    override var intrinsicContentSize: NSSize { NSSize(width: NotificationGlyph.size, height: NotificationGlyph.size) }

    override func draw(_ dirtyRect: NSRect) {
        NotificationGlyph.draw(kind, in: bounds, theme: theme)
    }
}

// MARK: - One Notification

/// One notification of the popover or of the page's list.
@MainActor
final class NotificationRowView: AlertsSurfaceView {
    private static let oneLineHeight: CGFloat = 44
    private static let lineHeight: CGFloat = 16

    /// Words around the rows, the same for all of them.
    struct Words: Equatable {
        var action = ""
        var dismiss = ""
        var unread = ""
    }

    private(set) var row: NotificationRow
    private var words = Words()
    /// The popover is glass: its ink is another one than the page's.
    let isOnGlass: Bool
    var isMenuTarget = false { didSet { if isMenuTarget != oldValue { updateTrailing() } } }

    var onPick: (() -> Void)?
    var onOpen: (() -> Void)?
    var onOpenMenu: ((CGPoint) -> Void)?
    var onReplay: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onBeginBodyPress: ((NSEvent) -> Bool)?
    var onDragBodyPress: ((NSEvent) -> Void)?
    var onEndBodyPress: ((NSEvent) -> Void)?

    let timeLink: AlertsLinkView
    let dismissButton: KeelIconButton
    var isHovered = false { didSet { if isHovered != oldValue { updateTrailing() } } }
    var isBodyPressed = false { didSet { if isBodyPressed != oldValue { needsDisplay = true } } }
    private var isTrackingBodyPress = false

    init(row: NotificationRow, isOnGlass: Bool, theme: KeelTheme) {
        self.row = row
        self.isOnGlass = isOnGlass
        timeLink = AlertsLinkView(size: 11, theme: theme)
        dismissButton = KeelIconButton(symbolName: "xmark", accessibilityTitle: "", sizeStyle: .compact20, theme: theme)
        super.init(theme: theme)
        addSubview(timeLink)
        addSubview(dismissButton)
        timeLink.onPress = { [weak self] in self?.onReplay?() }
        dismissButton.onAction = { [weak self] in self?.onDismiss?() }
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    func show(_ next: NotificationRow, words nextWords: Words) {
        guard next != row || nextWords != words else { return }
        row = next
        words = nextWords
        timeLink.text = next.timeText
        timeLink.toolTip = next.replayTooltip
        dismissButton.toolTip = nextWords.dismiss
        dismissButton.setAccessibilityLabel(nextWords.dismiss)
        toolTip = next.title
        let spoken = [next.title, next.timeText, next.kindText, next.needsAction ? nextWords.action : "", next.isUnread ? nextWords.unread : ""]
        setAccessibilityLabel(spoken.filter { !$0.isEmpty }.spokenList())
        setAccessibilitySelected(next.isSelected)
        updateTrailing()
        needsLayout = true
    }

    /// The dot of an unread row gives way to the button that dismisses it.
    private func updateTrailing() {
        // The menu of the row lies over it: the pointer is there, not here.
        dismissButton.isHidden = !(row.isSelected || (isHovered && !isMenuTarget))
        needsDisplay = true
    }

    func cancelChildPointerInteractions(clearHover: Bool = false) {
        isTrackingBodyPress = false
        isBodyPressed = false
        if clearHover { isHovered = false }
        timeLink.cancelActivePointerInteraction(clearHover: clearHover)
        dismissButton.cancelActivePointerInteraction(clearHover: clearHover)
    }

    // MARK: Mouse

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
            onOpen?()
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

    // MARK: Layout and Drawing

    private static let textEdge: CGFloat = 8 + NotificationGlyph.size + 9

    /// A long title takes a second line. The room for the button that dismisses is always kept, so that nothing moves under
    /// the pointer.
    private func titleLines(forWidth width: CGFloat) -> [String] {
        let room = width - 6 - dismissButton.intrinsicContentSize.width - 9 - Self.textEdge
        return KeelTypography.inTwoLines(row.title, font: titleFont, width: room)
    }

    private var titleFont: NSFont { KeelTypography.systemFont(ofSize: 13, weight: row.isUnread ? .semibold : .regular) }

    func height(forWidth width: CGFloat) -> CGFloat {
        Self.oneLineHeight + CGFloat(titleLines(forWidth: width).count - 1) * Self.lineHeight
    }

    private var textHeight: CGFloat { 32 + bounds.height - Self.oneLineHeight }

    override func layout() {
        super.layout()
        let textTop = ((bounds.height - textHeight) * 0.5).rounded()
        let linkSize = timeLink.intrinsicContentSize
        place(timeLink, x: Self.textEdge, y: textTop + textHeight - 14 - 3, width: linkSize.width, height: 20)
        let side = dismissButton.intrinsicContentSize
        place(dismissButton, x: bounds.width - 6 - side.width, midY: bounds.midY)
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius: CGFloat = 7
        if row.isSelected {
            KeelDrawing.fillRoundedRect(bounds, radius: radius, color: theme.selectedRowOverlay)
        }
        if isHovered {
            KeelDrawing.fillRoundedRect(bounds, radius: radius, color: theme.hoverOverlay)
        }
        if isMenuTarget {
            KeelDrawing.strokeRoundedRect(bounds.insetBy(dx: 0.75, dy: 0.75), radius: radius, lineWidth: 1.5, color: theme.tint)
        }
        if row.needsAction {
            KeelDrawing.fillRoundedRect(
                CGRect(x: 0, y: 6, width: 3, height: bounds.height - 12),
                radius: 1.5,
                color: theme.dangerFill
            )
        }
        let glyph = CGRect(x: 8, y: (bounds.height - NotificationGlyph.size) * 0.5, width: NotificationGlyph.size, height: NotificationGlyph.size)
        NotificationGlyph.draw(row.kind, in: glyph, theme: theme)

        let hasTrailing = row.isUnread || !dismissButton.isHidden
        let trailing: CGFloat = dismissButton.isHidden ? (row.isUnread ? 8 : 0) : dismissButton.intrinsicContentSize.width
        let textRight = bounds.width - 6 - trailing - (hasTrailing ? 9 : 0)
        let textTop = ((bounds.height - textHeight) * 0.5).rounded()
        let secondLine = textTop + textHeight - 14
        for (index, line) in titleLines(forWidth: bounds.width).enumerated() {
            drawText(
                line,
                x: Self.textEdge,
                y: textTop + CGFloat(index) * Self.lineHeight,
                width: textRight - Self.textEdge,
                height: Self.lineHeight,
                font: titleFont,
                color: isOnGlass ? theme.glassInk : theme.text
            )
        }
        var x = Self.textEdge + timeLink.intrinsicContentSize.width + 7
        let small = KeelTypography.systemFont(ofSize: 11)
        let kindWidth = KeelTypography.measureSingleLine(row.kindText, font: small).width + 1
        let actionFont = KeelTypography.systemFont(ofSize: 11, weight: .semibold)
        let actionWidth = KeelTypography.measureSingleLine(words.action, font: actionFont).width + 1
        let avail = textRight - x
        // Rule (`A158`): draw each word whole or not at all; kind gives way first while Action stays; red stripe always stays.
        if row.needsAction {
            if kindWidth + 7 + actionWidth <= avail {
                drawText(row.kindText, x: x, y: secondLine, width: kindWidth, height: 14, font: small, color: theme.muted)
                x += kindWidth + 7
                drawText(words.action, x: x, y: secondLine, width: actionWidth, height: 14, font: actionFont, color: theme.danger)
            } else if actionWidth <= avail {
                drawText(words.action, x: x, y: secondLine, width: actionWidth, height: 14, font: actionFont, color: theme.danger)
            }
        } else if kindWidth <= avail {
            drawText(row.kindText, x: x, y: secondLine, width: kindWidth, height: 14, font: small, color: theme.muted)
        }
        if row.isUnread, dismissButton.isHidden {
            let dot = CGRect(x: bounds.width - 6 - 8, y: bounds.midY - 4, width: 8, height: 8)
            KeelDrawing.fillRoundedRect(dot, radius: 4, color: theme.accent)
        }
    }

    private func drawText(_ text: String, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, font: NSFont, color: NSColor) {
        guard width > 0 else { return }
        KeelTypography.drawSingleLine(
            text,
            in: CGRect(x: x, y: y, width: width, height: height),
            font: font,
            color: color,
            alignment: .left
        )
    }
}

// MARK: - Notifications by Day

/// The notifications of one filter or category under the titles of their days, newest first.
@MainActor
final class NotificationListView: AlertsSurfaceView {
    /// Measures that differ between the popover and the page.
    struct Metrics {
        var rowMargin: CGFloat
        var titleInsets: NSEdgeInsets
        var isOnGlass: Bool

        static let popover = Metrics(rowMargin: 6, titleInsets: NSEdgeInsets(top: 8, left: 16, bottom: 3, right: 16), isOnGlass: true)
        static let page = Metrics(rowMargin: 8, titleInsets: NSEdgeInsets(top: 10, left: 12, bottom: 4, right: 12), isOnGlass: false)
    }

    var onPick: ((String) -> Void)?
    var onOpen: ((String) -> Void)?
    var onOpenMenu: ((String, CGPoint, NSView) -> Void)?
    var onReplay: ((String) -> Void)?
    var onDismiss: ((String) -> Void)?
    var onShowAll: (() -> Void)?
    var onMenuTargetGone: (() -> Void)?

    private enum RowControl: Equatable {
        case body
        case timeLink
        case dismiss
    }

    private struct RowPlace: Equatable {
        let topInWindow: CGFloat
        let height: CGFloat
    }

    private enum ListAction: Equatable {
        case pick(String)
        case open(String)
        case replay(String)
        case dismiss(String)
    }

    private typealias PointerGuard = KeelPointerGuard<String, RowControl, RowPlace, ListAction>

    private let metrics: Metrics
    private let pointerGuard: PointerGuard
    private var scrollTracker: KeelPointerScrollTracker?
    private var trackingAreaRef: NSTrackingArea?
    private var hoveredRowId: String?
    private var lastRowIds: [String] = []
    private var lastSpotRowIds: [String] = []
    private var lastRowFrames: [String: CGRect] = [:]
    private var pendingStructureReconcile = false
    private var lastMenuTargetId: String?
    private var lastWords = NotificationRowView.Words()
    private var lastEmptyText = ""
    private var lastShowAllTitle: String?
    private var hasShownOnce = false

    private(set) var groups: [NotificationRowGroup] = []
    private var titles: [AlertsTextView] = []
    private var rows: [String: NotificationRowView] = [:]
    let emptyLabel: AlertsTextView
    let showAllButton: KeelButton

    init(metrics: Metrics, clock: any KeelClock = SystemClock(), theme: KeelTheme) {
        self.metrics = metrics
        self.pointerGuard = PointerGuard(clock: clock)
        emptyLabel = AlertsTextView(
            size: metrics.isOnGlass ? 12 : 13,
            lineHeight: 16,
            ink: metrics.isOnGlass ? .mutedOnGlass : .muted,
            wraps: true,
            placement: metrics.isOnGlass ? .leading : .center,
            theme: theme
        )
        showAllButton = KeelButton(title: "", size: .small, theme: theme)
        super.init(theme: theme)
        addSubview(emptyLabel)
        addSubview(showAllButton)
        showAllButton.onAction = { [weak self] in self?.onShowAll?() }
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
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
        for view in rows.values {
            view.cancelChildPointerInteractions(clearHover: clearHover)
        }
        if clearHover {
            setHoveredRow(nil)
        }
    }

    private func setHoveredRow(_ id: String?) {
        guard hoveredRowId != id else { return }
        if let prev = hoveredRowId { rows[prev]?.isHovered = false }
        hoveredRowId = id
        if let id { rows[id]?.isHovered = true }
    }

    private func rowPlace(for view: NotificationRowView) -> RowPlace {
        let winRect = window != nil ? view.convert(view.bounds, to: nil) : view.frame
        let topY = (winRect.maxY * 2).rounded() / 2
        let h = (winRect.height * 2).rounded() / 2
        return RowPlace(topInWindow: topY, height: h)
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
        for id in lastRowIds {
            guard let view = rows[id], view.frame.contains(localPt) else { continue }
            let rowPt = view.convert(winPt, from: nil)
            let control: RowControl
            if !view.dismissButton.isHidden && view.dismissButton.frame.contains(rowPt) {
                control = .dismiss
            } else if !view.timeLink.isHidden && view.timeLink.frame.contains(rowPt) {
                control = .timeLink
            } else {
                control = .body
            }
            return PointerGuard.Spot(
                windowPoint: winPt,
                isInside: true,
                thing: id,
                control: control,
                place: rowPlace(for: view)
            )
        }
        return PointerGuard.Spot(windowPoint: winPt, isInside: true, thing: nil, control: nil, place: nil)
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
            guard !isHiddenOrHasHiddenAncestor, let view = rows[press.thing] else { return false }
            guard rowPlace(for: view) == press.initialPlace else { return false }
            let rowPt = view.convert(press.pressPointInWindow, from: nil)
            switch press.control {
            case .body:
                return view.bounds.contains(rowPt)
            case .timeLink:
                return !view.timeLink.isHidden && view.timeLink.frame.contains(rowPt)
            case .dismiss:
                return !view.dismissButton.isHidden && view.dismissButton.frame.contains(rowPt)
            }
        }
        if invalidated, let press = pointerGuard.activePress {
            rows[press.thing]?.cancelChildPointerInteractions(clearHover: false)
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
            setHoveredRow(nil)
            for view in rows.values {
                view.cancelChildPointerInteractions(clearHover: true)
            }
        }
        if pointerGuard.lastSpot != nil {
            lastSpotRowIds = lastRowIds
        }
    }

    private func handleScroll(isUserMechanism: Bool) {
        let isUser = isUserMechanism && (lastSpotRowIds == lastRowIds)
        let outcome = pointerGuard.noteScroll(isUserInitiated: isUser) { [weak self] fallback in
            self?.currentSpot(fallbackToWindowPointer: fallback)
        }
        if isUser {
            lastSpotRowIds = lastRowIds
            if let spot = pointerGuard.lastSpot, spot.isInside {
                setHoveredRow(spot.thing)
            } else {
                setHoveredRow(nil)
            }
        } else if outcome == .armedGuard || outcome == .clearHover {
            setHoveredRow(nil)
            for view in rows.values {
                view.cancelChildPointerInteractions(clearHover: true)
            }
        }
    }

    private func handleLiveScrollEnded() {
        let sameStructure = (lastSpotRowIds == lastRowIds)
        if sameStructure {
            handleScroll(isUserMechanism: true)
        } else {
            reconcileAfterStructureChange(fromLayout: false)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let nextSpot = spot(atWindowPoint: event.locationInWindow)
        lastSpotRowIds = lastRowIds
        guard pointerGuard.notePointerMoved(to: nextSpot) else { return }
        setHoveredRow(nextSpot.isInside ? nextSpot.thing : nil)
    }

    override func mouseExited(with event: NSEvent) {
        if pointerGuard.hasActivePress {
            _ = pointerGuard.dragPress(isOverPressedControl: false)
            setHoveredRow(nil)
            return
        }
        pointerGuard.notePointerExited()
        setHoveredRow(nil)
    }

    private func makeControlGate(for id: String, control: RowControl, action: ListAction) -> KeelPointerControlGate {
        KeelPointerControlGate(
            allowsHover: { [weak self] _ in
                guard let self else { return true }
                return !self.pointerGuard.isHoverSuppressed
            },
            beginPress: { [weak self] winPt in
                guard let self else { return false }
                let current = self.spot(atWindowPoint: winPt)
                let prep = self.pointerGuard.prepareForPress(at: current)
                if prep == .armedGuard {
                    self.setHoveredRow(nil)
                }
                self.lastSpotRowIds = self.lastRowIds
                guard current.thing == id, current.control == control else {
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
                    isInside
                        && press.thing == id
                        && press.control == control
                        && releaseSpot.isInside
                        && releaseSpot.thing == id
                        && releaseSpot.control == control
                }
                if releaseSpot.isInside, isExposed {
                    self.setHoveredRow(self.pointerGuard.isHoverSuppressed ? nil : releaseSpot.thing)
                    _ = self.pointerGuard.notePointerMoved(to: releaseSpot)
                    self.lastSpotRowIds = self.lastRowIds
                } else {
                    self.setHoveredRow(nil)
                    self.pointerGuard.notePointerExited()
                }
                return resolved == action
            }
        )
    }

    private func beginBodyPress(for id: String, event: NSEvent) -> Bool {
        let winPt = event.locationInWindow
        let current = spot(atWindowPoint: winPt)
        let prep = pointerGuard.prepareForPress(at: current)
        if prep == .armedGuard {
            setHoveredRow(nil)
        }
        lastSpotRowIds = lastRowIds
        guard !pointerGuard.isGuarded(at: current), current.isInside, current.thing == id, current.control == .body else {
            pointerGuard.swallowPress()
            return false
        }
        let clicks = pointerGuard.effectiveClickCount(event.clickCount, on: id)
        let action: ListAction = (clicks >= 2 && onOpen != nil) ? .open(id) : .pick(id)
        let ok = pointerGuard.beginPress(at: current, action: action, resetsClickChain: false)
        if ok { rows[id]?.isBodyPressed = true }
        return ok
    }

    private func dragBodyPress(for id: String, event: NSEvent) {
        guard let view = rows[id] else { return }
        validateActivePress()
        guard let press = pointerGuard.activePress, !press.isInvalidated else {
            view.isBodyPressed = false
            return
        }
        let rowPt = view.convert(event.locationInWindow, from: nil)
        let inside = view.bounds.contains(rowPt) && visibleRect.intersection(bounds).contains(convert(event.locationInWindow, from: nil))
        if pointerGuard.dragPress(isOverPressedControl: inside) {
            view.isBodyPressed = inside
        }
    }

    private func endBodyPress(for id: String, event: NSEvent) {
        rows[id]?.isBodyPressed = false
        if pointerGuard.isSwallowingPress {
            _ = pointerGuard.endPress(isExposed: false) { _ in false }
            return
        }
        validateActivePress()
        let winPt = event.locationInWindow
        let isExposed = KeelPointer.isExposedAt(winPt, in: self)
        let releaseSpot = spot(atWindowPoint: winPt)
        let resolved = pointerGuard.endPress(at: releaseSpot, isExposed: isExposed) { press in
            press.thing == id
                && press.control == .body
                && releaseSpot.isInside
                && releaseSpot.thing == id
                && releaseSpot.control == .body
        }
        if releaseSpot.isInside, isExposed {
            setHoveredRow(pointerGuard.isHoverSuppressed ? nil : releaseSpot.thing)
            _ = pointerGuard.notePointerMoved(to: releaseSpot)
            lastSpotRowIds = lastRowIds
        } else {
            setHoveredRow(nil)
            pointerGuard.notePointerExited()
        }
        guard let resolved else {
            pointerGuard.resetClickChain()
            return
        }
        switch resolved {
        case .pick(let targetId):
            onPick?(targetId)
        case .open(let targetId):
            onOpen?(targetId)
        case .replay(let targetId):
            onReplay?(targetId)
        case .dismiss(let targetId):
            onDismiss?(targetId)
        }
    }

    func show(
        _ next: [NotificationRowGroup],
        words: NotificationRowView.Words,
        menuTargetId: String?,
        emptyText: String,
        showAllTitle: String? = nil
    ) {
        if hasShownOnce,
           next == groups,
           words == lastWords,
           menuTargetId == lastMenuTargetId,
           emptyText == lastEmptyText,
           showAllTitle == lastShowAllTitle {
            return
        }
        hasShownOnce = true
        lastWords = words
        lastEmptyText = emptyText
        lastShowAllTitle = showAllTitle

        let nextIds = next.flatMap { $0.rows.map(\.id) }
        let idsChanged = nextIds != lastRowIds
        if let prevMenu = lastMenuTargetId, menuTargetId != nil, !nextIds.contains(prevMenu) {
            onMenuTargetGone?()
        }
        lastMenuTargetId = menuTargetId

        groups = next
        let ids = Set(nextIds)
        for (id, view) in rows where !ids.contains(id) {
            view.cancelChildPointerInteractions(clearHover: true)
            view.removeFromSuperview()
            rows[id] = nil
        }
        while titles.count > next.count {
            titles.removeLast().removeFromSuperview()
        }
        while titles.count < next.count {
            let title = AlertsTextView(
                size: 11,
                lineHeight: 14,
                weight: .semibold,
                ink: metrics.isOnGlass ? .mutedOnGlass : .muted,
                theme: theme
            )
            addSubview(title)
            titles.append(title)
        }
        for (title, group) in zip(titles, next) {
            title.text = group.title
            for row in group.rows {
                let view = rowView(for: row)
                view.show(row, words: words)
                view.isMenuTarget = row.id == menuTargetId
            }
        }
        emptyLabel.text = next.isEmpty ? emptyText : ""
        showAllButton.title = showAllTitle ?? ""
        showAllButton.isHidden = !next.isEmpty || showAllTitle == nil
        lastRowIds = nextIds
        let changedLayout = layoutIfChanged([next, emptyText, showAllTitle])
        if idsChanged {
            pendingStructureReconcile = true
            if pointerGuard.hasActivePress { validateActivePress() }
            if !changedLayout {
                reconcileAfterStructureChange(fromLayout: false)
            }
        }
    }

    func rowView(_ id: String) -> NotificationRowView? { rows[id] }

    private func rowView(for row: NotificationRow) -> NotificationRowView {
        if let known = rows[row.id] { return known }
        let view = NotificationRowView(row: row, isOnGlass: metrics.isOnGlass, theme: theme)
        let id = row.id
        view.onPick = { [weak self] in self?.onPick?(id) }
        view.onOpen = { [weak self] in self?.onOpen?(id) }
        view.onReplay = { [weak self] in self?.onReplay?(id) }
        view.onDismiss = { [weak self] in self?.onDismiss?(id) }
        view.onOpenMenu = { [weak self, weak view] point in
            guard let self, let view else { return }
            self.onOpenMenu?(id, point, view)
        }
        view.onBeginBodyPress = { [weak self] event in self?.beginBodyPress(for: id, event: event) ?? false }
        view.onDragBodyPress = { [weak self] event in self?.dragBodyPress(for: id, event: event) }
        view.onEndBodyPress = { [weak self] event in self?.endBodyPress(for: id, event: event) }
        view.timeLink.pointerGate = makeControlGate(for: id, control: .timeLink, action: .replay(id))
        view.dismissButton.pointerGate = makeControlGate(for: id, control: .dismiss, action: .dismiss(id))
        rows[id] = view
        addSubview(view)
        return view
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width) { _, _ in }
    }

    override func layout() {
        super.layout()
        var nextFrames: [String: CGRect] = [:]
        nextFrames.reserveCapacity(rows.count)
        _ = arrange(width: bounds.width) { view, frame in
            view.frame = frame
            if let rowView = view as? NotificationRowView {
                nextFrames[rowView.row.id] = frame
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
        guard !groups.isEmpty else {
            let isPopover = metrics.isOnGlass
            let margin: CGFloat = isPopover ? 16 : 20
            var top: CGFloat = isPopover ? 14 : 40
            let height = emptyLabel.height(forWidth: width - margin * 2)
            place(emptyLabel, CGRect(x: margin, y: top, width: width - margin * 2, height: height))
            top += height
            if !showAllButton.isHidden {
                let size = showAllButton.intrinsicContentSize
                place(showAllButton, CGRect(x: ((width - size.width) * 0.5).rounded(), y: top + 6, width: size.width, height: size.height))
                top += 6 + size.height
            }
            return top + 14
        }
        var top: CGFloat = 0
        for (title, group) in zip(titles, groups) {
            let insets = metrics.titleInsets
            place(title, CGRect(x: insets.left, y: top + insets.top, width: width - insets.left - insets.right, height: 14))
            top += insets.top + 14 + insets.bottom
            for row in group.rows {
                guard let view = rows[row.id] else { continue }
                let rowWidth = width - metrics.rowMargin * 2
                let rowHeight = view.height(forWidth: rowWidth)
                place(view, CGRect(x: metrics.rowMargin, y: top, width: rowWidth, height: rowHeight))
                top += rowHeight
            }
        }
        return top + 6
    }

    /// Keeps the selected row in sight while the arrow keys walk the list.
    func revealSelection() {
        guard let id = groups.flatMap(\.rows).first(where: \.isSelected)?.id, let view = rows[id] else { return }
        withProgrammaticScroll {
            view.scrollToVisible(view.bounds.insetBy(dx: 0, dy: -4))
        }
    }
}

// MARK: - A Quiet Line

/// Why something could not be done here, as one quiet line that goes by itself (A124). It takes no room without one.
@MainActor
final class AlertsNoteStripView: AlertsSurfaceView {
    private let insets: NSEdgeInsets
    private(set) var line: KeelQuietLineView?
    var note: String? { line?.text }

    init(insets: NSEdgeInsets, theme: KeelTheme) {
        self.insets = insets
        super.init(theme: theme)
    }

    /// The height in which the whole note can be read.
    func height(forWidth width: CGFloat) -> CGFloat {
        guard let line else { return 0 }
        return insets.top + line.preferredHeight(forWidth: max(0, width - insets.left - insets.right)) + insets.bottom
    }

    /// Shows the first of `areas` that has something to say in the open list of the bell.
    func show(_ areas: [UndoArea], from coordinator: AlertsCoordinator) {
        let store = coordinator.store
        let shown = areas.lazy.compactMap { area in store.line(for: area).flatMap { store.place(of: $0) == .popover ? $0 : nil } }.first
        KeelQuietLineView.sync(
            &line, text: shown.map { store.engineText.note($0.text) }, tone: shown?.kind == .warning ? .warning : shown?.kind == .error ? .error : .neutral, in: self,
            theme: theme
        )
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let line else { return }
        place(line, x: insets.left, y: insets.top, width: bounds.width - insets.left - insets.right, height: max(0, bounds.height - insets.top - insets.bottom))
    }
}

// MARK: - Scrolling Column

/// A column whose contents may be longer than its frame.
@MainActor
final class AlertsScrollColumn: KeelScrollView {
    init(documentView: NSView) {
        super.init(frame: .zero)
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = true
        autohidesScrollers = true
        verticalScrollElasticity = .allowed
        self.documentView = documentView
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Gives the contents the height they need, at least that of the column. A scroll bar that takes room of its own
    /// (a Mac with a mouse) makes the column narrower as soon as it shows, so the contents are measured again.
    func fit(_ contentHeight: (CGFloat) -> CGFloat) {
        for _ in 0..<2 {
            let width = contentSize.width
            documentView?.frame = CGRect(x: 0, y: 0, width: width, height: max(contentHeight(width), contentSize.height))
            tile()
            if contentSize.width == width { return }
        }
    }
}
