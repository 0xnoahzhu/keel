import AppKit
import KeelCore
import KeelDomain
import KeelUI
import QuartzCore

/// Draws above glass and passes every click through.
@MainActor
private final class ChartBarPaintView: NSView {
    var onDraw: ((CGRect) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}

private func plainGlassBarFill() -> NSColor {
    NSColor(name: nil) { appearance in
        let match = appearance.bestMatch(from: [.darkAqua, .aqua])
        return match == .darkAqua ? KeelTheme.srgb(0xFF, 0xFF, 0xFF, alpha: 0.1) : KeelTheme.srgb(0x00, 0x00, 0x00, alpha: 0.06)
    }
}

// MARK: - The small controls of the chart (`.btn.sm`, `.pull.sm`, `.seg.sm`)

/// What the small controls in the head and the bar of the chart have in common: 20 pt high capsule, lighter under the pointer,
/// pressed as long as the button of the mouse is down. They act when it is let go over them, and by Space when Tab has put the
/// keyboard on them.
///
/// Standalone buttons (such as `Alert…` and the alert count in the quote header) carry their own `KeelGlassBody` (`usesOwnGlass = true`).
/// Controls seated inside the shared glass strip of `ChartToolbarView` set `usesOwnGlass = false` and draw plain pills above that strip.
@MainActor
public class ChartBarControl: KeelFlippedView, KeelThemeable {
    public var title: String {
        didSet {
            guard title != oldValue else { return }
            setAccessibilityLabel(title)
            invalidateIntrinsicContentSize()
            redrawFace()
        }
    }

    public var isEnabled: Bool = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { cancelPointerState(clearHover: true) }
            setAccessibilityEnabled(isEnabled)
            syncGlassBody()
        }
    }

    public var usesOwnGlass: Bool = true {
        didSet {
            guard usesOwnGlass != oldValue else { return }
            syncGlassBody()
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncGlassBody()
        }
    }

    var action: (() -> Void)?
    /// It shows something that is open: it keeps the look of being pressed.
    public var isShowingOpen = false {
        didSet { if isShowingOpen != oldValue { redrawFace() } }
    }

    /// Space, and the keys that a control adds to it.
    fileprivate var pressingKeyCodes: Set<UInt16> { [49] }
    fileprivate private(set) var isHovered = false
    fileprivate private(set) var isPressed = false
    private var trackingAreaRef: NSTrackingArea?
    fileprivate var glassBody: KeelGlassBody?
    private var focusOverlay: ChartBarPaintView?

    fileprivate var ownGlassTint: NSColor? { nil }
    fileprivate var stripActiveFill: NSColor? { nil }
    fileprivate var drawsStripWithOwnOverlay: Bool { false }

    fileprivate init(title: String, role: NSAccessibility.Role, theme: KeelTheme) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(role)
        setAccessibilityLabel(title)
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerState(clearHover: clearHover) }
        syncGlassBody()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

    override public func accessibilityChildren() -> [Any]? { [] }

    override public func becomeFirstResponder() -> Bool {
        redrawFace()
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        redrawFace()
        return super.resignFirstResponder()
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        if let glassBody, glassBody.frame != bounds { glassBody.frame = bounds }
        if let focusOverlay, focusOverlay.frame != bounds { focusOverlay.frame = bounds }
    }

    override public func layout() {
        super.layout()
        if let glassBody, glassBody.frame != bounds { glassBody.frame = bounds }
        if let focusOverlay, focusOverlay.frame != bounds { focusOverlay.frame = bounds }
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        action?()
        return true
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func cancelPointerState(clearHover: Bool) {
        let had = isPressed || (clearHover && isHovered)
        isPressed = false
        if clearHover { isHovered = false }
        if had { redrawFace() }
    }

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        redrawFace()
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        redrawFace()
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isHovered = true
        isPressed = true
        redrawFace()
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isPressed else { return }
        let isOver = bounds.contains(convert(event.locationInWindow, from: nil))
        guard isOver != isHovered else { return }
        isHovered = isOver
        redrawFace()
    }

    override public func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        isHovered = inside
        redrawFace()
        if isEnabled, !isHiddenOrHasHiddenAncestor, inside { action?() }
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled, pressingKeyCodes.contains(event.keyCode), !isHiddenOrHasHiddenAncestor else { return super.keyDown(with: event) }
        // A key that is held down presses once.
        if !event.isARepeat { action?() }
    }

    fileprivate func syncGlassBody() {
        if usesOwnGlass {
            if glassBody == nil {
                let body = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                body.onDraw = { [weak self] rect in self?.drawOnOwnGlass(in: rect) }
                let focus = ChartBarPaintView()
                focus.onDraw = { [weak self] rect in self?.drawFocusOverlay(in: rect) }
                addSubview(body)
                addSubview(focus)
                glassBody = body
                focusOverlay = focus
                body.frame = bounds
                focus.frame = bounds
            }
            glassBody?.theme = theme
            glassBody?.isUsable = isEnabled
            glassBody?.tint = isEnabled ? ownGlassTint : nil
        } else {
            glassBody?.removeFromSuperview()
            focusOverlay?.removeFromSuperview()
            glassBody = nil
            focusOverlay = nil
        }
        redrawFace()
    }

    fileprivate func redrawFace() {
        if let glassBody {
            glassBody.needsDisplay = true
            focusOverlay?.needsDisplay = true
        } else {
            needsDisplay = true
        }
    }

    private func drawFocusOverlay(in rect: CGRect) {
        guard window?.firstResponder === self, isEnabled, rect.width > 0, rect.height > 0 else { return }
        KeelDrawing.drawFocusRing(rect, radius: rect.height * 0.5, color: theme.focusRing)
    }

    private func drawOnOwnGlass(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        if drawsStripWithOwnOverlay { return }
        let radius = rect.height * 0.5
        let showingPressed = (isPressed && isHovered) || isShowingOpen
        if isEnabled, !theme.isWindowInactive, isHovered || showingPressed {
            let overlay = showingPressed && glassBody?.isPlain == true ? theme.pressOverlay : theme.glassGlow
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: overlay)
        }
        drawFace(in: rect)
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard !usesOwnGlass, !drawsStripWithOwnOverlay, bounds.width > 0, bounds.height > 0 else { return }
        let radius = bounds.height * 0.5
        let alpha: CGFloat = isEnabled ? 1 : 0.42
        if let fill = stripActiveFill {
            KeelDrawing.fillRoundedRect(bounds, radius: radius, color: fill.faded(by: alpha))
        }
        let showingPressed = (isPressed && isHovered) || isShowingOpen
        if isEnabled, !theme.isWindowInactive {
            if showingPressed {
                KeelDrawing.fillRoundedRect(bounds, radius: radius, color: theme.glassPress)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(bounds, radius: radius, color: theme.glassGlow)
            }
        }
        if let edge = theme.controlEdge, stripActiveFill != nil {
            KeelDrawing.strokeRoundedRect(bounds, radius: radius, color: edge.faded(by: alpha))
        }
        drawFace(in: bounds)
        if window?.firstResponder === self, isEnabled {
            KeelDrawing.drawFocusRing(bounds, radius: radius, color: theme.focusRing)
        }
    }

    fileprivate func drawFace(in rect: CGRect) {}

    fileprivate func ink(_ color: NSColor) -> NSColor {
        isEnabled ? color : color.withAlphaComponent(color.alphaComponent * 0.42)
    }

    fileprivate static let font = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .regular, tabularDigits: false)
    fileprivate static let selectedFont = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .semibold, tabularDigits: false)

    fileprivate static func width(of title: String) -> CGFloat {
        exactWidth(of: title, font: font)
    }

    fileprivate static func selectedWidth(of title: String) -> CGFloat {
        exactWidth(of: title, font: selectedFont)
    }
}

/// The width of a line as it is drawn, in half points: rounded up to whole ones the bar would grow by a point with every button.
@MainActor
private func exactWidth(of text: String, font: NSFont) -> CGFloat {
    ceil((text as NSString).size(withAttributes: [.font: font]).width * 2) / 2
}

/// `Alert…` with its bell in the colour of alerts (`.ch-alert`).
@MainActor
public final class TradeAlertHeaderButton: ChartBarControl {
    public var disabledReason: String? {
        didSet { showToolTip() }
    }

    public var customToolTip: String? {
        didSet { showToolTip() }
    }

    override public var isEnabled: Bool {
        didSet { showToolTip() }
    }

    public var onAction: (() -> Void)? {
        get { action }
        set { action = newValue }
    }

    public convenience init(title: String, theme: KeelTheme = .default) {
        self.init(title: title, role: .button, theme: theme)
    }

    private func showToolTip() {
        toolTip = isEnabled ? customToolTip : disabledReason
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: Self.width(of: title) + 2 * ChartButtonLook.padding + 17, height: ChartButtonLook.height)
    }

    override fileprivate func drawFace(in rect: CGRect) {
        let left = ChartButtonLook.padding
        KeelDrawing.drawSymbol(
            named: "bell", in: CGRect(x: left, y: rect.midY - 7, width: 14, height: 14), pointSize: 12, weight: .regular,
            color: ink(theme.isWindowInactive ? theme.glassInk : theme.warningFill)
        )
        KeelTypography.drawSingleLine(
            title, in: CGRect(x: left + 18, y: 0, width: max(0, rect.width - left - 18 - 4), height: rect.height), font: Self.font, color: ink(theme.glassInk)
        )
    }
}

/// The number of alerts of the symbol, right beside `Alert…` (`.ch-aln`).
@MainActor
public final class TradeAlertCountHeaderButton: ChartBarControl {
    public var countText: String {
        get { title }
        set { title = newValue }
    }

    public var onAction: (() -> Void)? {
        get { action }
        set { action = newValue }
    }

    public convenience init(countText: String, theme: KeelTheme = .default) {
        self.init(title: countText, role: .button, theme: theme)
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: max(ChartButtonLook.height, Self.width(of: title) + 12), height: ChartButtonLook.height)
    }

    override fileprivate func drawFace(in rect: CGRect) {
        KeelTypography.drawSingleLine(
            title, in: rect, font: Self.font, color: ink(theme.isWindowInactive ? theme.glassInk : theme.warning), alignment: .center
        )
    }
}

/// `More`, `Indicators`, `Measure`, `Patterns`: a title and one chevron.
/// When active inside the shared glass strip (for example an unpinned interval like `1h ▾`, or an active Measure / Patterns tool),
/// it sits under the same neutral grey glass lens as a chosen segment with ordinary ink of weight 600 (`A152`, `A153`).
@MainActor
public final class CompactToolbarPullDownButton: ChartBarControl {
    public var capsuleHeight: CGFloat = ChartButtonLook.height {
        didSet {
            guard capsuleHeight != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            syncGlassBody()
        }
    }

    public var isTintedActive: Bool = false {
        didSet {
            guard isTintedActive != oldValue else { return }
            syncGlassBody()
        }
    }

    public var onPress: (() -> Void)? {
        get { action }
        set { action = newValue }
    }

    let activeLens = KeelGlassLens()
    private var stripFaceOverlay: ChartBarPaintView?

    /// The Down arrow opens it too, as it opens every pull-down button of macOS.
    override fileprivate var pressingKeyCodes: Set<UInt16> { [49, 125] }
    override fileprivate var drawsStripWithOwnOverlay: Bool { isTintedActive }

    public convenience init(title: String, theme: KeelTheme = .default) {
        self.init(title: title, role: .popUpButton, theme: theme)
    }

    private var lensInset: CGFloat { capsuleHeight > ChartButtonLook.height ? 3 : 2 }

    private var stripLensRect: CGRect {
        let inset = lensInset
        let rect = bounds.insetBy(dx: inset, dy: inset)
        return rect.isNull ? .zero : rect
    }

    private static func buttonFont(forHeight height: CGFloat, isSelected: Bool) -> NSFont {
        if height > ChartButtonLook.height {
            return KeelTypography.systemFont(ofSize: KeelControlSize.largeCapsule.fontSize, weight: isSelected ? .semibold : .regular)
        }
        return isSelected ? Self.selectedFont : Self.font
    }

    public static func measuredWidth(for title: String, height: CGFloat = ChartButtonLook.height) -> CGFloat {
        let titleW = ceil(KeelTypography.measureSingleLine(title, font: buttonFont(forHeight: height, isSelected: true)).width)
        let extra: CGFloat = height > ChartButtonLook.height ? 34 : 30
        return max(KeelMetrics.segmentMinPieceWidth(forCapsuleHeight: height), titleW + extra)
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: Self.measuredWidth(for: title, height: capsuleHeight), height: capsuleHeight)
    }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutStripLens()
    }

    override public func layout() {
        super.layout()
        layoutStripLens()
    }

    override fileprivate func syncGlassBody() {
        super.syncGlassBody()
        if isTintedActive {
            if activeLens.superview !== self {
                if let body = glassBody {
                    addSubview(activeLens, positioned: .above, relativeTo: body)
                } else {
                    addSubview(activeLens)
                }
            }
            if stripFaceOverlay == nil {
                let overlay = ChartBarPaintView()
                overlay.onDraw = { [weak self] rect in self?.drawStripLensFace(in: rect) }
                addSubview(overlay, positioned: .above, relativeTo: activeLens)
                stripFaceOverlay = overlay
            }
            activeLens.theme = theme
            activeLens.isUsable = isEnabled
            layoutStripLens()
        } else {
            activeLens.removeFromSuperview()
            stripFaceOverlay?.removeFromSuperview()
            stripFaceOverlay = nil
        }
        redrawFace()
    }

    override fileprivate func redrawFace() {
        super.redrawFace()
        stripFaceOverlay?.needsDisplay = true
    }

    private func layoutStripLens() {
        guard isTintedActive, activeLens.superview === self else { return }
        let lensRect = stripLensRect
        if lensRect.width > 0, lensRect.height > 0 {
            activeLens.put(KeelDropWay.Place(middle: lensRect.midX, width: lensRect.width), y: lensRect.minY, height: lensRect.height)
        }
        if let stripFaceOverlay, stripFaceOverlay.frame != bounds {
            stripFaceOverlay.frame = bounds
        }
    }

    private func drawStripLensFace(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let lensRect = stripLensRect
        let lensRadius = lensRect.height * 0.5
        let showingPressed = (isPressed && isHovered) || isShowingOpen
        if isEnabled, !theme.isWindowInactive, showingPressed, lensRect.width > 0, lensRect.height > 0 {
            KeelDrawing.fillRoundedRect(lensRect, radius: lensRadius, color: theme.glassPointerOverlay(isPressed: true, isPlain: activeLens.isPlain))
        }
        if theme.increaseContrast, let edge = theme.controlEdge, lensRect.width > 1, lensRect.height > 1 {
            let insetRect = lensRect.insetBy(dx: 0.5, dy: 0.5)
            KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, lensRadius - 0.5), color: isEnabled ? edge : edge.faded(by: KeelTheme.disabledStrength))
        }
        drawFace(in: rect)
        if !usesOwnGlass, window?.firstResponder === self, isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: rect.height * 0.5, color: theme.focusRing)
        }
    }

    override fileprivate func drawFace(in rect: CGRect) {
        let color = ink(theme.glassInk)
        let isLarge = capsuleHeight > ChartButtonLook.height
        let leadInset: CGFloat = isLarge ? 10 : 8
        let chevronTrail: CGFloat = isLarge ? 18 : 16
        KeelTypography.drawSingleLine(
            title,
            in: CGRect(x: leadInset, y: 0, width: max(0, rect.width - leadInset - chevronTrail - 4), height: rect.height),
            font: Self.buttonFont(forHeight: capsuleHeight, isSelected: isTintedActive),
            color: color
        )
        let chevron = NSBezierPath()
        let cx = rect.maxX - (isLarge ? 13 : 12)
        chevron.move(to: CGPoint(x: cx - 4, y: rect.midY - 2))
        chevron.line(to: CGPoint(x: cx, y: rect.midY + 2))
        chevron.line(to: CGPoint(x: cx + 4, y: rect.midY - 2))
        chevron.lineWidth = 1.6
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        color.withAlphaComponent(color.alphaComponent * 0.7).setStroke()
        chevron.stroke()
    }
}

/// `Extended Hours`: a quiet tint of the accent colour while it is on, grey in a window that is not active (`A91`).
@MainActor
public final class CompactToolbarToggleButton: ChartBarControl {
    public var isOn: Bool = true {
        didSet {
            setAccessibilityValue(isOn ? 1 : 0)
            if oldValue != isOn { syncGlassBody() }
        }
    }

    public var onToggle: (() -> Void)? {
        get { action }
        set { action = newValue }
    }

    override fileprivate var ownGlassTint: NSColor? {
        guard isOn else { return nil }
        return theme.isWindowInactive ? theme.glassSelectedPill : theme.glassSwitchedOn
    }
    override fileprivate var stripActiveFill: NSColor? {
        guard isOn else { return nil }
        return theme.isWindowInactive ? theme.glassSelectedPill : theme.glassSwitchedOn
    }

    public convenience init(title: String, theme: KeelTheme = .default) {
        self.init(title: title, role: .button, theme: theme)
        setAccessibilityValue(1)
    }

    public static func measuredWidth(for title: String) -> CGFloat {
        width(of: title) + 20
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: Self.measuredWidth(for: title), height: ChartButtonLook.height)
    }

    override fileprivate func drawFace(in rect: CGRect) {
        KeelTypography.drawSingleLine(
            title, in: rect.insetBy(dx: 4, dy: 0), font: Self.font,
            color: ink(isOn && !theme.isWindowInactive ? theme.accentInk : theme.glassInk), alignment: .center
        )
    }
}

/// Group 1 (full): the strip of chart ranges (`5D 1M 3M YTD 1Y 5Y Max`) inside its own capsule glass body (`A157`, `CHART-BAR.md` §1).
/// No lens is drawn when no range is active; choosing a range lights it and clicking the active range restores the whole stretch.
@MainActor
public final class ChartRangeStripView: KeelFlippedView, KeelThemeable {
    public var chips: [ChartRangeChipDisplayItem] = [] {
        didSet {
            guard chips != oldValue else { return }
            let oldSelectedId = oldValue.first(where: \.isSelected)?.id
            let newSelectedId = chips.first(where: \.isSelected)?.id
            let labelsChanged = oldValue.map(\.shortLabel) != chips.map(\.shortLabel)
            if labelsChanged {
                hoveredIndex = nil
                toolTip = nil
                invalidateIntrinsicContentSize()
                needsLayout = true
                if grip != nil { _ = cancelGrip() }
            }
            if grip == nil {
                syncLens(glide: !labelsChanged && oldSelectedId != nil && newSelectedId != nil && oldSelectedId != newSelectedId)
            }
            redrawAll()
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            bar.theme = theme
            bar.tint = theme.glassBar
            lens.theme = theme
            redrawAll()
        }
    }

    public var onSelectRange: ((ChartRangeId) -> Void)?

    private struct Grip {
        let pressedIndex: Int
        let startX: CGFloat
        let offset: CGFloat
        var moved: Bool
        var isFar: Bool
    }

    public let bar: KeelGlassBody
    public let lens: KeelGlassLens
    private let wordsView = ChartBarPaintView()
    private let focusView = ChartBarPaintView()
    private var hoveredIndex: Int?
    private var pressedIndex: Int?
    private var grip: Grip?
    public private(set) var isHeld = false
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)
    private var trackingAreaRef: NSTrackingArea?

    private static let focusPad: CGFloat = 6
    private static let font = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .regular, tabularDigits: true)
    private static let selectedFont = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .semibold, tabularDigits: true)

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        bar.plainFill = plainGlassBarFill()
        lens.isHidden = true

        wordsView.onDraw = { [weak self] _ in self?.drawWords() }
        focusView.onDraw = { [weak self] _ in self?.drawFocusRing() }
        for view in [bar, lens, wordsView, focusView] as [NSView] { addSubview(view) }
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            _ = self.cancelGrip()
            if clearHover {
                self.setHovered(nil)
                self.hasPlacedLens = false
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var capsuleHeight: CGFloat { bounds.height > 0 ? bounds.height : ChartButtonLook.height }
    private var lensInset: CGFloat { 2 }

    public static func pieceWidth(for shortLabel: String) -> CGFloat {
        let minWidth = KeelMetrics.segmentMinPieceWidth(forCapsuleHeight: ChartButtonLook.height)
        return max(minWidth, exactWidth(of: shortLabel, font: selectedFont) + 16)
    }

    public static func measuredWidth(for chips: [ChartRangeChipDisplayItem]) -> CGFloat {
        let minWidth = KeelMetrics.segmentMinPieceWidth(forCapsuleHeight: ChartButtonLook.height)
        return max(minWidth, chips.reduce(0) { $0 + pieceWidth(for: $1.shortLabel) })
    }

    private func pieceRects() -> [CGRect] {
        let h = capsuleHeight
        var x: CGFloat = 0
        return chips.map { chip in
            let w = Self.pieceWidth(for: chip.shortLabel)
            defer { x += w }
            return CGRect(x: x, y: 0, width: w, height: h)
        }
    }

    private func chipRects() -> [CGRect] {
        let inset = lensInset
        return pieceRects().map { $0.insetBy(dx: inset, dy: inset) }
    }

    private func clampedPlace(middle: CGFloat, width: CGFloat, height: CGFloat = 1) -> KeelDropWay.Place {
        let inset = lensInset
        let maxW = max(1, bounds.width - inset * 2)
        let w = min(width, maxW)
        let lo = inset + w * 0.5
        let hi = max(lo, bounds.width - inset - w * 0.5)
        return KeelDropWay.Place(middle: min(max(middle, lo), hi), width: w, height: height)
    }

    private var selectedIndex: Int? { chips.firstIndex(where: \.isSelected) }

    private func chipIndex(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        return pieceRects().firstIndex { $0.contains(point) }
    }

    private func chipIndex(at event: NSEvent) -> Int? {
        chipIndex(at: convert(event.locationInWindow, from: nil))
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override public func accessibilityChildren() -> [Any]? {
        zip(chips, pieceRects()).map { chip, rect in
            KeelChoiceElement.make(label: chip.tooltip, rect: rect, in: self, isSelected: chip.isSelected) { [weak self] in
                guard chip.isAvailable else { return }
                self?.onSelectRange?(chip.id)
            }
        }
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: Self.measuredWidth(for: chips), height: ChartButtonLook.height)
    }

    override public var acceptsFirstResponder: Bool { !chips.isEmpty && !isBeingClicked }

    override public func becomeFirstResponder() -> Bool {
        focusView.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        focusView.needsDisplay = true
        return super.resignFirstResponder()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    @discardableResult
    private func cancelGrip() -> Bool {
        guard grip != nil || isHeld || pressedIndex != nil else { return false }
        grip = nil
        pressedIndex = nil
        isHeld = false
        KeelPointer.cancelDrag = nil
        syncLens(glide: false)
        redrawAll()
        return true
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override public func layout() {
        super.layout()
        layoutParts()
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0, !chips.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    private func redrawAll() {
        wordsView.needsDisplay = true
        focusView.needsDisplay = true
    }

    private func layoutParts() {
        let inset = lensInset
        let validBounds = !bounds.isNull && bounds.width > inset * 2 && bounds.height > inset * 2
        let barFrame = validBounds ? bounds : .zero
        if bar.frame != barFrame { bar.frame = barFrame }
        if wordsView.frame != bounds { wordsView.frame = bounds }
        let focusFrame = validBounds ? bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if focusView.frame != focusFrame { focusView.frame = focusFrame }

        let rects = chipRects()
        guard validBounds, let selIdx = selectedIndex, rects.indices.contains(selIdx) else {
            lens.isHidden = (grip == nil)
            return
        }
        lens.isHidden = false
        let target = rects[selIdx]
        let place = clampedPlace(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        let placeChanged = abs(lens.place.middle - place.middle) > 0.5 || abs(lens.place.width - place.width) > 0.5
        if grip == nil, (!hasPlacedLens || rowChanged || placeChanged) {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private func syncLens(glide shouldGlide: Bool) {
        let inset = lensInset
        let rects = chipRects()
        guard bounds.width > inset * 2, bounds.height > inset * 2,
              let selIdx = selectedIndex, rects.indices.contains(selIdx) else {
            lens.isHidden = (grip == nil)
            return
        }
        lens.isHidden = false
        let target = rects[selIdx]
        let place = clampedPlace(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        if shouldGlide, !rowChanged, hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
            lens.glide(to: place, low: inset, high: bounds.width - inset)
        } else {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    override public func keyDown(with event: NSEvent) {
        let step: Int
        switch event.keyCode {
        case 123: step = -1
        case 124: step = 1
        default: return super.keyDown(with: event)
        }
        let chosen = selectedIndex
        var index = chosen.map { $0 + step } ?? (step > 0 ? 0 : chips.count - 1)
        while chips.indices.contains(index), !chips[index].isAvailable { index += step }
        if chips.indices.contains(index) { onSelectRange?(chips[index].id) }
    }

    override public func updateTrackingAreas() {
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

    private func setHovered(_ index: Int?) {
        guard index != hoveredIndex else { return }
        hoveredIndex = index
        toolTip = index.map { chips[$0].tooltip }
        redrawAll()
    }

    private var swell: (width: CGFloat, height: CGFloat) {
        lens.isPlain || theme.reduceMotion ? (0, 1) : (4, 1.15)
    }

    private func isFarVertically(_ point: CGPoint) -> Bool {
        point.y < bounds.minY - 32 || point.y > bounds.maxY + 32
    }

    override public func mouseMoved(with event: NSEvent) { setHovered(chipIndex(at: event)) }
    override public func mouseExited(with event: NSEvent) { setHovered(nil) }

    override public func mouseDown(with event: NSEvent) {
        let rects = chipRects()
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = chipIndex(at: pt), chips.indices.contains(idx), chips[idx].isAvailable else { return }
        pressedIndex = idx
        isHeld = true
        setHovered(idx)
        let onCurrent = (idx == selectedIndex)
        let offset = onCurrent ? rects[idx].midX - pt.x : 0
        grip = Grip(pressedIndex: idx, startX: pt.x, offset: offset, moved: false, isFar: false)
        KeelPointer.cancelDrag = { [weak self] in self?.cancelGrip() ?? false }
        lens.isHidden = false
        if !lens.isPlain {
            let target = clampedPlace(middle: rects[idx].midX, width: rects[idx].width + swell.width, height: swell.height)
            if onCurrent || selectedIndex == nil {
                lastRowMetrics = (rects[idx].minY, rects[idx].height)
                lens.put(clampedPlace(middle: rects[idx].midX, width: rects[idx].width), y: rects[idx].minY, height: rects[idx].height)
                lens.hold(at: target)
            } else {
                lens.glide(to: target, low: lensInset, high: bounds.width - lensInset)
            }
        }
        redrawAll()
    }

    override public func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        setHovered(chipIndex(at: pt))
        guard var g = grip else { return }
        let rects = chipRects()
        guard !rects.isEmpty else { return }
        let far = isFarVertically(pt)
        if !g.moved, abs(pt.x - g.startX) >= 3 || far { g.moved = true }
        guard g.moved else { return }
        g.isFar = far
        grip = g
        if far {
            if let selIdx = selectedIndex, rects.indices.contains(selIdx) {
                lens.hold(at: clampedPlace(middle: rects[selIdx].midX, width: rects[selIdx].width, height: 1))
            } else {
                lens.isHidden = true
            }
        } else {
            lens.isHidden = false
            let clampedX = min(max(pt.x + g.offset, rects[0].midX), rects.last!.midX)
            let k = rects.lastIndex { $0.midX <= clampedX } ?? 0
            let next = min(k + 1, rects.count - 1)
            let share = next == k ? 0 : (clampedX - rects[k].midX) / max(1, rects[next].midX - rects[k].midX)
            let w = rects[k].width + (rects[next].width - rects[k].width) * share
            lens.hold(at: clampedPlace(middle: clampedX, width: w + swell.width, height: swell.height))
        }
        redrawAll()
    }

    override public func mouseUp(with event: NSEvent) {
        guard let g = grip else {
            pressedIndex = nil
            isHeld = false
            return
        }
        grip = nil
        pressedIndex = nil
        isHeld = false
        KeelPointer.cancelDrag = nil
        let rects = chipRects()
        let pt = convert(event.locationInWindow, from: nil)
        let far = isFarVertically(pt)

        let chosenIndex: Int?
        if far {
            chosenIndex = nil
        } else if g.moved {
            let clampedX = min(max(pt.x + g.offset, rects.first?.midX ?? 0), rects.last?.midX ?? 0)
            chosenIndex = chips.indices
                .filter { $0 < rects.count && chips[$0].isAvailable }
                .min { abs(rects[$0].midX - clampedX) < abs(rects[$1].midX - clampedX) }
        } else {
            chosenIndex = chipIndex(at: pt) == g.pressedIndex ? g.pressedIndex : nil
        }

        if let chosenIndex, chips.indices.contains(chosenIndex), chips[chosenIndex].isAvailable {
            let target = rects[chosenIndex]
            lens.isHidden = false
            lens.glide(to: clampedPlace(middle: target.midX, width: target.width), low: lensInset, high: bounds.width - lensInset)
            hasPlacedLens = true
            onSelectRange?(chips[chosenIndex].id)
        } else {
            syncLens(glide: true)
        }
        redrawAll()
    }

    override public func draw(_ dirtyRect: NSRect) {}

    private func drawWords() {
        let rects = chipRects()
        guard !rects.isEmpty else { return }
        for (index, (chip, rect)) in zip(chips, rects).enumerated() {
            let radius = rect.height * 0.5
            if !theme.isWindowInactive, grip == nil || lens.isPlain, chip.isAvailable {
                if pressedIndex == index, lens.isPlain {
                    KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassPress)
                } else if hoveredIndex == index, !chip.isSelected, !isHeld {
                    KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassHover)
                }
            }
            if chip.isSelected, !isHeld, theme.increaseContrast, let edge = theme.controlEdge {
                let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
                if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                    KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, radius - 0.5), color: edge)
                }
            }
            let color = chip.isAvailable ? theme.glassInk : theme.faint
            KeelTypography.drawSingleLine(chip.shortLabel, in: rect, font: chip.isSelected ? Self.selectedFont : Self.font, color: color, alignment: .center)
        }
    }

    private func drawFocusRing() {
        guard window?.firstResponder === self else { return }
        let rect = focusView.bounds
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !face.isNull, face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }
}

/// Group 2: visible calendar & pinned intervals plus `More ▾` seated together in ONE capsule glass body (`.seg.sm.ch-ivs`, `A157`, `CHART-BAR.md` §1).
/// A single neutral grey glass lens (`KeelGlassLens`) glides between chosen intervals and `More ▾`, and never escapes the capsule.
@MainActor
public final class CompactPinnedIntervalsView: KeelFlippedView, KeelThemeable {
    public var chips: [ChartPinnedChipDisplayItem] = [] {
        didSet {
            guard !isApplyingBatch, chips != oldValue else { return }
            let oldSelectedPiece = oldSelectedPieceIndex(chips: oldValue, isMoreSelected: isMoreSelected)
            let newSelectedPiece = selectedPieceIndex
            let layoutChanged = oldValue.map(\.shortLabel) != chips.map(\.shortLabel) || oldValue.map(\.id) != chips.map(\.id)
            if layoutChanged {
                hoveredPiece = nil
                isKeyboardOnMore = false
                toolTip = nil
                invalidateIntrinsicContentSize()
                needsLayout = true
                if grip != nil { _ = cancelGrip() }
            }
            if grip == nil {
                syncLens(glide: !layoutChanged && oldSelectedPiece != nil && newSelectedPiece != nil && oldSelectedPiece != newSelectedPiece)
            }
            redrawAll()
        }
    }

    public var moreTitle: String = "More" {
        didSet {
            guard !isApplyingBatch, moreTitle != oldValue else { return }
            hoveredPiece = nil
            invalidateIntrinsicContentSize()
            needsLayout = true
            if grip == nil { syncLens(glide: false) }
            redrawAll()
        }
    }

    public var isMoreSelected: Bool = false {
        didSet {
            guard !isApplyingBatch, isMoreSelected != oldValue else { return }
            if grip == nil { syncLens(glide: false) }
            redrawAll()
        }
    }

    public var isMoreShowingOpen: Bool = false {
        didSet {
            guard isMoreShowingOpen != oldValue else { return }
            redrawAll()
        }
    }

    public var moreToolTip: String = ""
    public var moreAccessibilityLabel: String = "More"
    private var isApplyingBatch = false

    /// Atomically updates interval chips and the trailing `More ▾` segment so selection moves in one transition
    /// (gliding inside an unchanged bar, snapping without flicker when layout changes, `A157`).
    public func apply(
        chips nextChips: [ChartPinnedChipDisplayItem],
        moreTitle nextMoreTitle: String,
        isMoreSelected nextIsMoreSelected: Bool,
        moreAccessibilityLabel nextMoreA11y: String
    ) {
        let oldChips = chips
        let oldMoreTitle = moreTitle
        let oldIsMoreSelected = isMoreSelected
        let oldSelected = oldSelectedPieceIndex(chips: oldChips, isMoreSelected: oldIsMoreSelected)
        let changed = oldChips != nextChips || oldMoreTitle != nextMoreTitle || oldIsMoreSelected != nextIsMoreSelected
        moreAccessibilityLabel = nextMoreA11y
        guard changed else { return }

        let layoutChanged = oldChips.map(\.id) != nextChips.map(\.id)
            || oldChips.map(\.shortLabel) != nextChips.map(\.shortLabel)
            || oldMoreTitle != nextMoreTitle

        isApplyingBatch = true
        chips = nextChips
        moreTitle = nextMoreTitle
        isMoreSelected = nextIsMoreSelected
        isApplyingBatch = false

        if layoutChanged {
            hoveredPiece = nil
            isKeyboardOnMore = false
            toolTip = nil
            invalidateIntrinsicContentSize()
            needsLayout = true
            if grip != nil { _ = cancelGrip() }
        }
        let newSelected = selectedPieceIndex
        if oldSelected != newSelected {
            isKeyboardOnMore = false
        }
        if grip == nil {
            syncLens(glide: !layoutChanged && oldSelected != nil && newSelected != nil && oldSelected != newSelected)
        }
        redrawAll()
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncGlassBodies()
            lens.theme = theme
            redrawAll()
        }
    }

    public var onSelectInterval: ((String) -> Void)?
    public var onPressMore: (() -> Void)?

    private struct Grip {
        let pressedIndex: Int
        let startX: CGFloat
        let offset: CGFloat
        var moved: Bool
        var isFar: Bool
    }

    public let bar: KeelGlassBody
    public let lens: KeelGlassLens
    private let wordsView = ChartBarPaintView()
    private let focusView = ChartBarPaintView()
    private var hoveredPiece: Int?
    private var pressedIndex: Int?
    private var isMorePressed = false
    private var isKeyboardOnMore = false
    private var grip: Grip?
    public private(set) var isHeld = false
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)
    private var trackingAreaRef: NSTrackingArea?

    private static let focusPad: CGFloat = 6

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        bar.plainFill = plainGlassBarFill()
        syncGlassBodies()

        wordsView.onDraw = { [weak self] _ in self?.drawWords() }
        focusView.onDraw = { [weak self] _ in self?.drawFocusRing() }

        for view in [bar, lens, wordsView, focusView] as [NSView] {
            addSubview(view)
        }
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            _ = self.cancelGrip()
            if clearHover {
                self.setHovered(nil)
                self.hasPlacedLens = false
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private static let font = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .regular, tabularDigits: true)
    private static let selectedFont = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .semibold, tabularDigits: true)
    private static let moreFont = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .regular, tabularDigits: false)
    private static let moreSelectedFont = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .semibold, tabularDigits: false)

    private var capsuleHeight: CGFloat { bounds.height > 0 ? bounds.height : ChartButtonLook.height }
    private var lensInset: CGFloat { 2 }

    public static func chipWidth(for shortLabel: String) -> CGFloat {
        let minWidth = KeelMetrics.segmentMinPieceWidth(forCapsuleHeight: ChartButtonLook.height)
        return max(minWidth, exactWidth(of: shortLabel, font: selectedFont) + 16)
    }

    public static func moreWidth(for title: String) -> CGFloat {
        let minWidth = KeelMetrics.segmentMinPieceWidth(forCapsuleHeight: ChartButtonLook.height)
        return max(minWidth, exactWidth(of: title, font: moreSelectedFont) + 30)
    }

    private func syncGlassBodies() {
        bar.theme = theme
        bar.tint = theme.glassBar
    }

    private func redrawAll() {
        wordsView.needsDisplay = true
        focusView.needsDisplay = true
    }

    private func allPieceRects() -> [CGRect] {
        let h = capsuleHeight
        var x: CGFloat = 0
        var rects: [CGRect] = chips.map { chip in
            let w = Self.chipWidth(for: chip.shortLabel)
            defer { x += w }
            return CGRect(x: x, y: 0, width: w, height: h)
        }
        let mw = Self.moreWidth(for: moreTitle)
        rects.append(CGRect(x: x, y: 0, width: mw, height: h))
        return rects
    }

    private func chipPieceRects() -> [CGRect] {
        Array(allPieceRects().dropLast())
    }

    public var moreSegmentRect: CGRect {
        allPieceRects().last ?? .zero
    }

    private func insetRects() -> [CGRect] {
        let inset = lensInset
        return allPieceRects().map { $0.insetBy(dx: inset, dy: inset) }
    }

    private func clampedPlace(middle: CGFloat, width: CGFloat, height: CGFloat = 1, low: CGFloat? = nil, high: CGFloat? = nil) -> KeelDropWay.Place {
        let inset = lensInset
        let loEdge = low ?? inset
        let hiEdge = high ?? (bounds.width - inset)
        let maxW = max(1, hiEdge - loEdge)
        let w = min(width, maxW)
        let lo = loEdge + w * 0.5
        let hi = max(lo, hiEdge - w * 0.5)
        return KeelDropWay.Place(middle: min(max(middle, lo), hi), width: w, height: height)
    }

    private func oldSelectedPieceIndex(chips: [ChartPinnedChipDisplayItem], isMoreSelected: Bool) -> Int? {
        if let idx = chips.firstIndex(where: \.isSelected) { return idx }
        return isMoreSelected ? chips.count : nil
    }

    private var selectedPieceIndex: Int? {
        oldSelectedPieceIndex(chips: chips, isMoreSelected: isMoreSelected)
    }

    private var selectedChipIndex: Int? { chips.firstIndex(where: \.isSelected) }

    private func pieceIndex(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        return allPieceRects().firstIndex { $0.contains(point) }
    }

    private func pieceIndex(at event: NSEvent) -> Int? {
        pieceIndex(at: convert(event.locationInWindow, from: nil))
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override public func accessibilityChildren() -> [Any]? {
        let rects = allPieceRects()
        var children: [Any] = zip(chips, rects.prefix(chips.count)).map { chip, rect in
            KeelChoiceElement.make(label: chip.tooltip, rect: rect, in: self, isSelected: chip.isSelected) { [weak self] in
                guard chip.isAvailable else { return }
                self?.onSelectInterval?(chip.id)
            }
        }
        if let moreRect = rects.last {
            children.append(
                PageAccessibilityElement.make(
                    label: moreAccessibilityLabel,
                    rect: moreRect,
                    in: self,
                    isSelected: isMoreSelected
                ) { [weak self] in
                    self?.onPressMore?()
                }
            )
        }
        return children
    }

    override public var intrinsicContentSize: NSSize {
        let h = ChartButtonLook.height
        let minWidth = KeelMetrics.segmentMinPieceWidth(forCapsuleHeight: h)
        let contentRight = allPieceRects().last?.maxX ?? minWidth
        return NSSize(width: max(minWidth, contentRight), height: h)
    }

    override public var acceptsFirstResponder: Bool { !isBeingClicked }

    override public func becomeFirstResponder() -> Bool {
        focusView.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        isKeyboardOnMore = false
        focusView.needsDisplay = true
        wordsView.needsDisplay = true
        return super.resignFirstResponder()
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    @discardableResult
    private func cancelGrip() -> Bool {
        guard grip != nil || isHeld || pressedIndex != nil || isMorePressed else { return false }
        grip = nil
        pressedIndex = nil
        isMorePressed = false
        isHeld = false
        KeelPointer.cancelDrag = nil
        syncLens(glide: false)
        redrawAll()
        return true
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override public func layout() {
        super.layout()
        layoutParts()
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0 {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    private func layoutParts() {
        let inset = lensInset
        let validBounds = !bounds.isNull && bounds.width > inset * 2 && bounds.height > inset * 2
        let barFrame = validBounds ? bounds : .zero
        if bar.frame != barFrame { bar.frame = barFrame }
        if wordsView.frame != bounds { wordsView.frame = bounds }
        let focusFrame = validBounds ? bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if focusView.frame != focusFrame { focusView.frame = focusFrame }

        let rects = insetRects()
        guard validBounds, let selIdx = selectedPieceIndex, rects.indices.contains(selIdx) else {
            lens.isHidden = (grip == nil)
            return
        }
        lens.isHidden = false
        let target = rects[selIdx]
        let place = clampedPlace(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        let placeChanged = abs(lens.place.middle - place.middle) > 0.5 || abs(lens.place.width - place.width) > 0.5
        if grip == nil, (!hasPlacedLens || rowChanged || placeChanged) {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private func syncLens(glide shouldGlide: Bool) {
        let inset = lensInset
        let rects = insetRects()
        guard bounds.width > inset * 2, bounds.height > inset * 2,
              let selIdx = selectedPieceIndex, rects.indices.contains(selIdx) else {
            lens.isHidden = (grip == nil)
            return
        }
        lens.isHidden = false
        let target = rects[selIdx]
        let place = clampedPlace(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        if shouldGlide, !rowChanged, hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
            lens.glide(to: place, low: inset, high: bounds.width - inset)
        } else {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    /// Left/Right arrows move across intervals and onto/off `More`; Space/Down opens `More` (`A157`).
    override public func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 49, 125, 36:
            if isKeyboardOnMore || isMoreSelected || chips.isEmpty {
                if !event.isARepeat { onPressMore?() }
                return
            }
            return super.keyDown(with: event)
        case 123: // Left
            if isKeyboardOnMore || isMoreSelected {
                isKeyboardOnMore = false
                if let lastAvail = chips.lastIndex(where: \.isAvailable) {
                    onSelectInterval?(chips[lastAvail].id)
                }
                redrawAll()
                return
            }
            let chosen = selectedChipIndex
            var index = chosen.map { $0 - 1 } ?? (chips.count - 1)
            while chips.indices.contains(index), !chips[index].isAvailable { index -= 1 }
            if chips.indices.contains(index) {
                onSelectInterval?(chips[index].id)
            }
        case 124: // Right
            if isKeyboardOnMore || isMoreSelected { return }
            let chosen = selectedChipIndex
            var index = chosen.map { $0 + 1 } ?? 0
            while chips.indices.contains(index), !chips[index].isAvailable { index += 1 }
            if chips.indices.contains(index) {
                onSelectInterval?(chips[index].id)
            } else {
                isKeyboardOnMore = true
                redrawAll()
            }
        default:
            return super.keyDown(with: event)
        }
    }

    override public func updateTrackingAreas() {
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

    private func setHovered(_ index: Int?) {
        guard index != hoveredPiece else { return }
        hoveredPiece = index
        if let idx = index {
            toolTip = idx < chips.count ? chips[idx].tooltip : moreToolTip
        } else {
            toolTip = nil
        }
        redrawAll()
    }

    private var swell: (width: CGFloat, height: CGFloat) {
        lens.isPlain || theme.reduceMotion ? (0, 1) : (4, 1.15)
    }

    private func isFarVertically(_ point: CGPoint) -> Bool {
        point.y < bounds.minY - 32 || point.y > bounds.maxY + 32
    }

    override public func mouseMoved(with event: NSEvent) { setHovered(pieceIndex(at: event)) }
    override public func mouseExited(with event: NSEvent) { setHovered(nil) }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = pieceIndex(at: pt) else { return }
        if idx == chips.count {
            isMorePressed = true
            setHovered(idx)
            redrawAll()
            return
        }
        let chipRects = Array(insetRects().prefix(chips.count))
        guard chips.indices.contains(idx), chipRects.indices.contains(idx), chips[idx].isAvailable else { return }
        pressedIndex = idx
        isHeld = true
        setHovered(idx)
        let onCurrent = (idx == selectedChipIndex)
        let offset = onCurrent ? chipRects[idx].midX - pt.x : 0
        grip = Grip(pressedIndex: idx, startX: pt.x, offset: offset, moved: false, isFar: false)
        KeelPointer.cancelDrag = { [weak self] in self?.cancelGrip() ?? false }
        lens.isHidden = false
        let lowBound = lensInset
        let highBound = chipRects.last?.maxX ?? (bounds.width - lensInset)
        if !lens.isPlain {
            let target = clampedPlace(middle: chipRects[idx].midX, width: chipRects[idx].width + swell.width, height: swell.height, low: lowBound, high: highBound)
            if onCurrent || selectedPieceIndex == nil {
                lastRowMetrics = (chipRects[idx].minY, chipRects[idx].height)
                lens.put(clampedPlace(middle: chipRects[idx].midX, width: chipRects[idx].width, low: lowBound, high: highBound), y: chipRects[idx].minY, height: chipRects[idx].height)
                lens.hold(at: target)
            } else {
                lens.glide(to: target, low: lowBound, high: highBound)
            }
        }
        redrawAll()
    }

    override public func mouseDragged(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        setHovered(pieceIndex(at: pt))
        if isMorePressed {
            redrawAll()
            return
        }
        guard var g = grip else { return }
        let rects = Array(insetRects().prefix(chips.count))
        guard !rects.isEmpty else { return }
        let far = isFarVertically(pt)
        if !g.moved, abs(pt.x - g.startX) >= 3 || far { g.moved = true }
        guard g.moved else { return }
        g.isFar = far
        grip = g
        let lowBound = lensInset
        let highBound = rects.last!.maxX
        if far {
            if let selIdx = selectedPieceIndex, insetRects().indices.contains(selIdx) {
                let home = insetRects()[selIdx]
                lens.hold(at: clampedPlace(middle: home.midX, width: home.width, height: 1))
            } else {
                lens.isHidden = true
            }
        } else {
            lens.isHidden = false
            let clampedX = min(max(pt.x + g.offset, rects[0].midX), rects.last!.midX)
            let k = rects.lastIndex { $0.midX <= clampedX } ?? 0
            let next = min(k + 1, rects.count - 1)
            let share = next == k ? 0 : (clampedX - rects[k].midX) / max(1, rects[next].midX - rects[k].midX)
            let w = rects[k].width + (rects[next].width - rects[k].width) * share
            lens.hold(at: clampedPlace(middle: clampedX, width: w + swell.width, height: swell.height, low: lowBound, high: highBound))
        }
        redrawAll()
    }

    override public func mouseUp(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if isMorePressed {
            isMorePressed = false
            let overMore = pieceIndex(at: pt) == chips.count
            setHovered(pieceIndex(at: pt))
            redrawAll()
            if overMore, !isHiddenOrHasHiddenAncestor { onPressMore?() }
            return
        }
        guard let g = grip else {
            pressedIndex = nil
            isHeld = false
            return
        }
        grip = nil
        pressedIndex = nil
        isHeld = false
        KeelPointer.cancelDrag = nil
        let rects = Array(insetRects().prefix(chips.count))
        let far = isFarVertically(pt)

        let chosenIndex: Int?
        if far {
            chosenIndex = nil
        } else if g.moved {
            let clampedX = min(max(pt.x + g.offset, rects.first?.midX ?? 0), rects.last?.midX ?? 0)
            chosenIndex = chips.indices
                .filter { $0 < rects.count && chips[$0].isAvailable }
                .min { abs(rects[$0].midX - clampedX) < abs(rects[$1].midX - clampedX) }
        } else {
            chosenIndex = pieceIndex(at: pt) == g.pressedIndex ? g.pressedIndex : nil
        }

        if let chosenIndex, chips.indices.contains(chosenIndex), chips[chosenIndex].isAvailable {
            isKeyboardOnMore = false
            let target = rects[chosenIndex]
            lens.isHidden = false
            lens.glide(to: clampedPlace(middle: target.midX, width: target.width), low: lensInset, high: bounds.width - lensInset)
            hasPlacedLens = true
            onSelectInterval?(chips[chosenIndex].id)
        } else {
            syncLens(glide: true)
        }
        redrawAll()
    }

    override public func draw(_ dirtyRect: NSRect) {}

    private func drawWords() {
        let allRects = allPieceRects()
        let inRects = insetRects()
        guard !allRects.isEmpty else { return }

        for (index, chip) in chips.enumerated() {
            let rect = inRects[index]
            let radius = rect.height * 0.5
            if !theme.isWindowInactive, grip == nil || lens.isPlain, chip.isAvailable {
                if pressedIndex == index, lens.isPlain {
                    KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassPress)
                } else if hoveredPiece == index, !chip.isSelected, !isHeld {
                    KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassHover)
                }
            }
            if chip.isSelected, !isHeld, theme.increaseContrast, let edge = theme.controlEdge {
                let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
                if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                    KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, radius - 0.5), color: edge)
                }
            }
            let color = chip.isAvailable ? theme.glassInk : theme.faint
            KeelTypography.drawSingleLine(chip.shortLabel, in: rect, font: chip.isSelected ? Self.selectedFont : Self.font, color: color, alignment: .center)
        }

        if let moreFull = allRects.last, let moreInset = inRects.last {
            let radius = moreInset.height * 0.5
            let isMoreHovered = hoveredPiece == chips.count
            let showingPressed = (isMorePressed && isMoreHovered) || isMoreShowingOpen
            if !theme.isWindowInactive {
                if showingPressed {
                    let overlay = isMoreSelected ? theme.glassPointerOverlay(isPressed: true, isPlain: lens.isPlain) : theme.glassPress
                    KeelDrawing.fillRoundedRect(moreInset, radius: radius, color: overlay)
                } else if (isMoreHovered || (isKeyboardOnMore && window?.firstResponder === self)), !isMoreSelected, !isHeld {
                    KeelDrawing.fillRoundedRect(moreInset, radius: radius, color: theme.glassHover)
                }
            }
            if isMoreSelected, !isHeld, theme.increaseContrast, let edge = theme.controlEdge {
                let insetRect = moreInset.insetBy(dx: 0.5, dy: 0.5)
                if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                    KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, radius - 0.5), color: edge)
                }
            }
            let color = theme.glassInk
            KeelTypography.drawSingleLine(
                moreTitle,
                in: CGRect(x: moreFull.minX + 8, y: 0, width: max(0, moreFull.width - 28), height: moreFull.height),
                font: isMoreSelected ? Self.moreSelectedFont : Self.moreFont,
                color: color,
                alignment: .left
            )
            let chevron = NSBezierPath()
            chevron.move(to: CGPoint(x: moreFull.maxX - 16, y: moreFull.midY - 2))
            chevron.line(to: CGPoint(x: moreFull.maxX - 12, y: moreFull.midY + 2))
            chevron.line(to: CGPoint(x: moreFull.maxX - 8, y: moreFull.midY - 2))
            chevron.lineWidth = 1.6
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            color.withAlphaComponent(color.alphaComponent * 0.7).setStroke()
            chevron.stroke()
        }
    }

    private func drawFocusRing() {
        guard window?.firstResponder === self else { return }
        let rect = focusView.bounds
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !face.isNull, face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }
}

/// Group 3: `Indicators ▾ Measure ▾ Patterns ▾` (full) or `Tools ▾` (collapsed) in ONE capsule glass body (`A157`, `CHART-BAR.md` §1).
/// One Tab stop with Left/Right arrows inside when full; Space or Down opens the focused menu.
@MainActor
public final class ChartToolsGroupView: KeelFlippedView, KeelThemeable {
    public enum Segment: Sendable, Hashable {
        case indicators, measure, patterns, tools
    }

    public var indicatorsTitle: String = "Indicators" { didSet { if indicatorsTitle != oldValue { invalidateSize() } } }
    public var measureTitle: String = "Measure" { didSet { if measureTitle != oldValue { invalidateSize() } } }
    public var patternsTitle: String = "Patterns" { didSet { if patternsTitle != oldValue { invalidateSize() } } }
    public var toolsTitle: String = "Tools" { didSet { if toolsTitle != oldValue { invalidateSize() } } }
    public var toolsToolTip: String = ""

    public var isCollapsed: Bool = false {
        didSet {
            guard isCollapsed != oldValue else { return }
            focusedIndex = 0
            hoveredIndex = nil
            toolTip = nil
            invalidateSize()
            syncLens()
            redrawAll()
        }
    }

    public var isMeasureActive: Bool = false {
        didSet { if isMeasureActive != oldValue { syncLens(); redrawAll() } }
    }

    public var isPatternActive: Bool = false {
        didSet { if isPatternActive != oldValue { syncLens(); redrawAll() } }
    }

    public var openSegment: Segment? {
        didSet { if openSegment != oldValue { redrawAll() } }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            bar.theme = theme
            bar.tint = theme.glassBar
            lens.theme = theme
            redrawAll()
        }
    }

    public var onPressSegment: ((Segment) -> Void)?

    public let bar: KeelGlassBody
    public let lens: KeelGlassLens
    private let wordsView = ChartBarPaintView()
    private let focusView = ChartBarPaintView()
    private var hoveredIndex: Int?
    private var pressedIndex: Int?
    private var focusedIndex: Int = 0
    private var trackingAreaRef: NSTrackingArea?

    private static let focusPad: CGFloat = 6
    private static let font = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .regular, tabularDigits: false)
    private static let selectedFont = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .semibold, tabularDigits: false)

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        bar.plainFill = plainGlassBarFill()
        lens.isHidden = true

        wordsView.onDraw = { [weak self] _ in self?.drawWords() }
        focusView.onDraw = { [weak self] _ in self?.drawFocusRing() }
        for view in [bar, lens, wordsView, focusView] as [NSView] { addSubview(view) }
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let had = self.pressedIndex != nil || (clearHover && self.hoveredIndex != nil)
            self.pressedIndex = nil
            if clearHover { self.hoveredIndex = nil; self.toolTip = nil }
            if had { self.redrawAll() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var capsuleHeight: CGFloat { bounds.height > 0 ? bounds.height : ChartButtonLook.height }
    private var lensInset: CGFloat { 2 }

    public static func segmentWidth(for title: String) -> CGFloat {
        let minWidth = KeelMetrics.segmentMinPieceWidth(forCapsuleHeight: ChartButtonLook.height)
        return max(minWidth, exactWidth(of: title, font: selectedFont) + 30)
    }

    public static func fullWidth(indicators: String, measure: String, patterns: String) -> CGFloat {
        segmentWidth(for: indicators) + segmentWidth(for: measure) + segmentWidth(for: patterns)
    }

    public static func collapsedWidth(tools: String) -> CGFloat {
        segmentWidth(for: tools)
    }

    public var visibleSegments: [Segment] {
        isCollapsed ? [.tools] : [.indicators, .measure, .patterns]
    }

    private func title(for segment: Segment) -> String {
        switch segment {
        case .indicators: return indicatorsTitle
        case .measure: return measureTitle
        case .patterns: return patternsTitle
        case .tools: return toolsTitle
        }
    }

    private func isActive(_ segment: Segment) -> Bool {
        switch segment {
        case .indicators: return false
        case .measure: return isMeasureActive
        case .patterns: return isPatternActive
        case .tools: return isMeasureActive || isPatternActive
        }
    }

    private func segmentRects() -> [CGRect] {
        let h = capsuleHeight
        var x: CGFloat = 0
        return visibleSegments.map { seg in
            let w = Self.segmentWidth(for: title(for: seg))
            defer { x += w }
            return CGRect(x: x, y: 0, width: w, height: h)
        }
    }

    public func segmentRect(for segment: Segment) -> CGRect {
        let segs = visibleSegments
        let rects = segmentRects()
        if let idx = segs.firstIndex(of: segment), rects.indices.contains(idx) {
            return rects[idx]
        }
        return bounds
    }

    private func invalidateSize() {
        invalidateIntrinsicContentSize()
        needsLayout = true
        redrawAll()
    }

    private func redrawAll() {
        wordsView.needsDisplay = true
        focusView.needsDisplay = true
    }

    override public var intrinsicContentSize: NSSize {
        let w = isCollapsed
            ? Self.collapsedWidth(tools: toolsTitle)
            : Self.fullWidth(indicators: indicatorsTitle, measure: measureTitle, patterns: patternsTitle)
        return NSSize(width: w, height: ChartButtonLook.height)
    }

    override public var acceptsFirstResponder: Bool { !isBeingClicked }

    override public func becomeFirstResponder() -> Bool {
        redrawAll()
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        redrawAll()
        return super.resignFirstResponder()
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override public func accessibilityChildren() -> [Any]? {
        zip(visibleSegments, segmentRects()).map { seg, rect in
            PageAccessibilityElement.make(
                label: title(for: seg),
                rect: rect,
                in: self,
                isSelected: isActive(seg)
            ) { [weak self] in
                self?.onPressSegment?(seg)
            }
        }
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override public func layout() {
        super.layout()
        layoutParts()
    }

    private func layoutParts() {
        let inset = lensInset
        let validBounds = !bounds.isNull && bounds.width > inset * 2 && bounds.height > inset * 2
        let barFrame = validBounds ? bounds : .zero
        if bar.frame != barFrame { bar.frame = barFrame }
        if wordsView.frame != bounds { wordsView.frame = bounds }
        let focusFrame = validBounds ? bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if focusView.frame != focusFrame { focusView.frame = focusFrame }
        syncLens()
    }

    private func syncLens() {
        let inset = lensInset
        guard bounds.width > inset * 2, bounds.height > inset * 2 else {
            lens.isHidden = true
            return
        }
        let segs = visibleSegments
        let rects = segmentRects()
        if let activeIdx = segs.firstIndex(where: { isActive($0) }), rects.indices.contains(activeIdx) {
            let target = rects[activeIdx].insetBy(dx: inset, dy: inset)
            if !target.isNull, target.width > 0, target.height > 0 {
                lens.isHidden = false
                lens.put(KeelDropWay.Place(middle: target.midX, width: target.width), y: target.minY, height: target.height)
                return
            }
        }
        lens.isHidden = true
    }

    override public func keyDown(with event: NSEvent) {
        let segs = visibleSegments
        switch event.keyCode {
        case 123: // Left
            if segs.count > 1 {
                focusedIndex = max(0, focusedIndex - 1)
                redrawAll()
            }
        case 124: // Right
            if segs.count > 1 {
                focusedIndex = min(segs.count - 1, focusedIndex + 1)
                redrawAll()
            }
        case 49, 125, 36: // Space, Down, Return
            guard !event.isARepeat, segs.indices.contains(focusedIndex) else { return }
            onPressSegment?(segs[focusedIndex])
        default:
            return super.keyDown(with: event)
        }
    }

    override public func updateTrackingAreas() {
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

    private func segmentIndex(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        return segmentRects().firstIndex { $0.contains(point) }
    }

    override public func mouseMoved(with event: NSEvent) {
        let idx = segmentIndex(at: convert(event.locationInWindow, from: nil))
        guard idx != hoveredIndex else { return }
        hoveredIndex = idx
        if let idx, visibleSegments.indices.contains(idx) {
            toolTip = visibleSegments[idx] == .tools ? toolsToolTip : nil
        } else {
            toolTip = nil
        }
        redrawAll()
    }

    override public func mouseExited(with event: NSEvent) {
        guard hoveredIndex != nil else { return }
        hoveredIndex = nil
        toolTip = nil
        redrawAll()
    }

    override public func mouseDown(with event: NSEvent) {
        let idx = segmentIndex(at: convert(event.locationInWindow, from: nil))
        pressedIndex = idx
        hoveredIndex = idx
        redrawAll()
    }

    override public func mouseDragged(with event: NSEvent) {
        guard pressedIndex != nil else { return }
        let idx = segmentIndex(at: convert(event.locationInWindow, from: nil))
        if idx != hoveredIndex {
            hoveredIndex = idx
            redrawAll()
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard let pressed = pressedIndex else { return }
        pressedIndex = nil
        let released = segmentIndex(at: convert(event.locationInWindow, from: nil))
        hoveredIndex = released
        redrawAll()
        if released == pressed, !isHiddenOrHasHiddenAncestor, visibleSegments.indices.contains(pressed) {
            onPressSegment?(visibleSegments[pressed])
        }
    }

    override public func draw(_ dirtyRect: NSRect) {}

    private func drawWords() {
        let segs = visibleSegments
        let rects = segmentRects()
        let inset = lensInset
        let isFocused = (window?.firstResponder === self)
        for (idx, (seg, fullRect)) in zip(segs, rects).enumerated() {
            let pillRect = fullRect.insetBy(dx: inset, dy: inset)
            let radius = pillRect.height * 0.5
            let active = isActive(seg)
            let showingPressed = (pressedIndex == idx && hoveredIndex == idx) || openSegment == seg
            if !theme.isWindowInactive {
                if showingPressed {
                    let overlay = active ? theme.glassPointerOverlay(isPressed: true, isPlain: lens.isPlain) : theme.glassPress
                    KeelDrawing.fillRoundedRect(pillRect, radius: radius, color: overlay)
                } else if (hoveredIndex == idx || (isFocused && segs.count > 1 && focusedIndex == idx)), !active {
                    KeelDrawing.fillRoundedRect(pillRect, radius: radius, color: theme.glassHover)
                }
            }
            if active, theme.increaseContrast, let edge = theme.controlEdge {
                let insetRect = pillRect.insetBy(dx: 0.5, dy: 0.5)
                if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                    KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, radius - 0.5), color: edge)
                }
            }
            let color = theme.glassInk
            KeelTypography.drawSingleLine(
                title(for: seg),
                in: CGRect(x: fullRect.minX + 8, y: 0, width: max(0, fullRect.width - 28), height: fullRect.height),
                font: active ? Self.selectedFont : Self.font,
                color: color,
                alignment: .left
            )
            let chevron = NSBezierPath()
            chevron.move(to: CGPoint(x: fullRect.maxX - 16, y: fullRect.midY - 2))
            chevron.line(to: CGPoint(x: fullRect.maxX - 12, y: fullRect.midY + 2))
            chevron.line(to: CGPoint(x: fullRect.maxX - 8, y: fullRect.midY - 2))
            chevron.lineWidth = 1.6
            chevron.lineCapStyle = .round
            chevron.lineJoinStyle = .round
            color.withAlphaComponent(color.alphaComponent * 0.7).setStroke()
            chevron.stroke()
        }
    }

    private func drawFocusRing() {
        guard window?.firstResponder === self else { return }
        let rect = focusView.bounds
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !face.isNull, face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }
}
