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
    fileprivate var isFullTintOwnGlass: Bool { false }
    fileprivate var stripActiveFill: NSColor? { nil }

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
        let radius = rect.height * 0.5
        let showingPressed = (isPressed && isHovered) || isShowingOpen
        if isEnabled, !theme.isWindowInactive, isHovered || showingPressed {
            let overlay: NSColor
            if isFullTintOwnGlass {
                overlay = showingPressed ? theme.glassPressOnTint : theme.glassGlowOnTint
            } else {
                overlay = showingPressed && glassBody?.isPlain == true ? theme.pressOverlay : theme.glassGlow
            }
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: overlay)
        }
        drawFace(in: rect)
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard !usesOwnGlass, bounds.width > 0, bounds.height > 0 else { return }
        let radius = bounds.height * 0.5
        let alpha: CGFloat = isEnabled ? 1 : 0.42
        if let fill = stripActiveFill {
            KeelDrawing.fillRoundedRect(bounds, radius: radius, color: fill.faded(by: alpha))
        }
        let showingPressed = (isPressed && isHovered) || isShowingOpen
        if isEnabled, !theme.isWindowInactive {
            if showingPressed {
                KeelDrawing.fillRoundedRect(bounds, radius: radius, color: isFullTintOwnGlass ? theme.glassPressOnTint : theme.glassPress)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(bounds, radius: radius, color: isFullTintOwnGlass ? theme.glassGlowOnTint : theme.glassGlow)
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

    fileprivate static func width(of title: String) -> CGFloat {
        exactWidth(of: title, font: font)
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
            named: "bell", in: CGRect(x: left, y: rect.midY - 6, width: 12, height: 12), pointSize: 10.5, weight: .regular,
            color: ink(theme.isWindowInactive ? theme.glassInk : theme.warningFill)
        )
        KeelTypography.drawSingleLine(
            title, in: CGRect(x: left + 17, y: 0, width: max(0, rect.width - left - 17 - 4), height: rect.height), font: Self.font, color: ink(theme.glassInk)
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
        NSSize(width: max(22, Self.width(of: title) + 2 * ChartButtonLook.padding), height: ChartButtonLook.height)
    }

    override fileprivate func drawFace(in rect: CGRect) {
        KeelTypography.drawSingleLine(
            title, in: rect, font: Self.font, color: ink(theme.isWindowInactive ? theme.glassInk : theme.warning), alignment: .center
        )
    }
}

/// `More`, `Indicators`, `Measure`, `Patterns`: a title and one chevron.
@MainActor
public final class CompactToolbarPullDownButton: ChartBarControl {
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

    /// The Down arrow opens it too, as it opens every pull-down button of macOS.
    override fileprivate var pressingKeyCodes: Set<UInt16> { [49, 125] }
    override fileprivate var ownGlassTint: NSColor? { isTintedActive ? theme.tint : nil }
    override fileprivate var isFullTintOwnGlass: Bool { isTintedActive }
    override fileprivate var stripActiveFill: NSColor? { isTintedActive ? theme.tint : nil }

    public convenience init(title: String, theme: KeelTheme = .default) {
        self.init(title: title, role: .popUpButton, theme: theme)
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: Self.width(of: title) + 30, height: ChartButtonLook.height)
    }

    override fileprivate func drawFace(in rect: CGRect) {
        let color = ink(isTintedActive ? theme.onTint : theme.glassInk)
        KeelTypography.drawSingleLine(title, in: CGRect(x: 8, y: 0, width: max(0, rect.width - 28), height: rect.height), font: Self.font, color: color)
        let chevron = NSBezierPath()
        chevron.move(to: CGPoint(x: rect.maxX - 16, y: rect.midY - 2))
        chevron.line(to: CGPoint(x: rect.maxX - 12, y: rect.midY + 2))
        chevron.line(to: CGPoint(x: rect.maxX - 8, y: rect.midY - 2))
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

    override public var intrinsicContentSize: NSSize {
        NSSize(width: Self.width(of: title) + 2 * ChartButtonLook.padding, height: ChartButtonLook.height)
    }

    override fileprivate func drawFace(in rect: CGRect) {
        KeelTypography.drawSingleLine(
            title, in: rect.insetBy(dx: 4, dy: 0), font: Self.font,
            color: ink(isOn && !theme.isWindowInactive ? theme.accentInk : theme.glassInk), alignment: .center
        )
    }
}

/// The strip of pinned intervals (`.seg.sm.ch-pins`): a capsule glass bar with a tinted glass capsule (2 pt air, white words)
/// under the chosen time frame at rest, becoming a clear glass lens while held or dragged (`A142`).
@MainActor
public final class CompactPinnedIntervalsView: KeelFlippedView, KeelThemeable {
    public var chips: [ChartPinnedChipDisplayItem] = [] {
        didSet {
            guard chips != oldValue else { return }
            let oldSelectedId = oldValue.first(where: \.isSelected)?.id
            let newSelectedId = chips.first(where: \.isSelected)?.id
            let countOrLabelsChanged = oldValue.map(\.shortLabel) != chips.map(\.shortLabel)
            if countOrLabelsChanged {
                invalidateIntrinsicContentSize()
                needsLayout = true
                if grip != nil { _ = cancelGrip() }
            }
            if grip == nil {
                syncLens(glide: !countOrLabelsChanged && oldSelectedId != nil && newSelectedId != nil && oldSelectedId != newSelectedId)
            }
            redrawAll()
        }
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

    private struct Grip {
        let pressedIndex: Int
        let startX: CGFloat
        let offset: CGFloat
        var moved: Bool
        var isFar: Bool
    }

    let bar: KeelGlassBody
    let selectedBody: KeelGlassBody
    let lens: KeelGlassLens
    private let wordsView = ChartBarPaintView()
    private let overView = ChartBarPaintView()
    private let brightView = ChartBarPaintView()
    private let openingLayer = CALayer()
    private let focusView = ChartBarPaintView()
    private var hoveredIndex: Int?
    private var pressedIndex: Int?
    private var grip: Grip?
    private(set) var isHeld = false
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)
    private var trackingAreaRef: NSTrackingArea?

    private static let inset: CGFloat = 2
    private static let focusPad: CGFloat = 6

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.selectedBody = KeelGlassBody(cornerRadius: nil, tint: theme.tint, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        bar.plainFill = plainGlassBarFill()
        selectedBody.tintsPlainFill = false
        syncGlassBodies()

        openingLayer.backgroundColor = NSColor.black.cgColor
        brightView.layer?.mask = openingLayer

        wordsView.onDraw = { [weak self] _ in self?.drawWords(bright: false) }
        overView.onDraw = { [weak self] _ in self?.drawWords(bright: false) }
        brightView.onDraw = { [weak self] _ in self?.drawWords(bright: true) }
        focusView.onDraw = { [weak self] _ in self?.drawFocusRing() }

        for view in [bar, wordsView, selectedBody, lens, overView, brightView, focusView] as [NSView] {
            addSubview(view)
        }
        lens.companions = [selectedBody.layer, openingLayer].compactMap(\.self)
        lens.onSettleFrame = { [weak self] box in
            guard let self else { return }
            if self.selectedBody.frame != box { self.selectedBody.frame = box }
        }
        applyHoldOpacity(held: false, animated: false)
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

    private func syncGlassBodies() {
        bar.theme = theme
        bar.tint = theme.glassBar
        selectedBody.theme = theme
        selectedBody.isFlat = theme.isWindowInactive
        selectedBody.tint = theme.isWindowInactive ? nil : theme.tint
        selectedBody.plainFill = theme.isWindowInactive ? theme.selectedRowUnfocused : theme.tint
    }

    private func syncLensCompanions() {
        let desired: [CALayer] = [selectedBody.layer, openingLayer].compactMap(\.self)
        if lens.companions.count != desired.count || zip(lens.companions, desired).contains(where: { $0 !== $1 }) {
            lens.companions = desired
        }
    }

    private func redrawAll() {
        wordsView.needsDisplay = true
        overView.needsDisplay = true
        brightView.needsDisplay = true
        focusView.needsDisplay = true
    }

    private func chipRects() -> [CGRect] {
        var x = Self.inset
        let h = max(1, ChartButtonLook.height - Self.inset * 2)
        return chips.map { chip in
            let width = max(26, exactWidth(of: chip.shortLabel, font: Self.font) + 2 * ChartButtonLook.padding)
            defer { x += width }
            return CGRect(x: x, y: Self.inset, width: width, height: h)
        }
    }

    private var selectedIndex: Int? {
        chips.firstIndex(where: \.isSelected)
    }

    private func chipIndex(at point: CGPoint) -> Int? {
        guard bounds.contains(point) else { return nil }
        return chipRects().firstIndex { $0.insetBy(dx: 0, dy: -Self.inset).contains(point) }
    }

    private func chipIndex(at event: NSEvent) -> Int? {
        chipIndex(at: convert(event.locationInWindow, from: nil))
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override public func accessibilityChildren() -> [Any]? {
        zip(chips, chipRects()).map { chip, rect in
            KeelChoiceElement.make(label: chip.tooltip, rect: rect, in: self, isSelected: chip.isSelected) { [weak self] in
                guard chip.isAvailable else { return }
                self?.onSelectInterval?(chip.id)
            }
        }
    }

    override public var intrinsicContentSize: NSSize {
        let contentRight = chipRects().last?.maxX ?? Self.inset
        return NSSize(width: max(26, contentRight + Self.inset), height: ChartButtonLook.height)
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

    private func applyHoldOpacity(held: Bool, animated: Bool) {
        isHeld = held
        let showGlass = held && !lens.isPlain
        let duration: CFTimeInterval = (!animated || theme.reduceMotion || window == nil) ? 0 : (held ? 0.12 : 0.28)
        let timing = CAMediaTimingFunction(name: held ? .easeOut : .easeInEaseOut)

        func set(_ layer: CALayer?, key: String, to value: CGFloat) {
            guard let layer else { return }
            if duration > 0 {
                let anim = CABasicAnimation(keyPath: key)
                anim.fromValue = layer.presentation()?.value(forKeyPath: key) ?? layer.value(forKeyPath: key)
                anim.duration = duration
                anim.timingFunction = timing
                layer.setValue(value, forKeyPath: key)
                layer.add(anim, forKey: key)
            } else {
                layer.removeAnimation(forKey: key)
                layer.setValue(value, forKeyPath: key)
            }
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        set(lens.layer, key: "opacity", to: showGlass ? 1 : 0)
        set(selectedBody.layer, key: "opacity", to: showGlass ? 0 : 1)
        set(brightView.layer, key: "opacity", to: showGlass ? 0 : 1)
        set(wordsView.layer, key: "opacity", to: showGlass ? 0 : 1)
        set(overView.layer, key: "opacity", to: showGlass ? 1 : 0)
        CATransaction.commit()
        lens.alphaValue = showGlass ? 1 : 0
        selectedBody.alphaValue = showGlass ? 0 : 1
        brightView.alphaValue = showGlass ? 0 : 1
        wordsView.alphaValue = showGlass ? 0 : 1
        overView.alphaValue = showGlass ? 1 : 0
        redrawAll()
    }

    @discardableResult
    private func cancelGrip() -> Bool {
        guard grip != nil || isHeld || pressedIndex != nil else { return false }
        grip = nil
        pressedIndex = nil
        KeelPointer.cancelDrag = nil
        applyHoldOpacity(held: false, animated: false)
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
        let plainDraw = OffscreenRenderer.isRenderingOffscreen || window == nil
        brightView.layer?.mask = plainDraw ? nil : openingLayer
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0, !chips.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    private func syncOpeningRadius(height: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        openingLayer.cornerRadius = max(2, height * 0.5)
        CATransaction.commit()
    }

    private func layoutParts() {
        syncLensCompanions()
        let validBounds = !bounds.isNull && bounds.width > Self.inset * 2 && bounds.height > Self.inset * 2
        let barFrame = validBounds ? bounds : .zero
        if bar.frame != barFrame { bar.frame = barFrame }
        for view in [wordsView, overView, brightView] {
            if view.frame != bounds { view.frame = bounds }
        }
        let focusFrame = validBounds ? bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if focusView.frame != focusFrame { focusView.frame = focusFrame }

        let rects = chipRects()
        guard validBounds, let selIdx = selectedIndex, rects.indices.contains(selIdx) else {
            lens.isHidden = (grip == nil)
            selectedBody.isHidden = true
            return
        }
        lens.isHidden = false
        selectedBody.isHidden = false
        let target = rects[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        let placeChanged = abs(lens.place.middle - place.middle) > 0.5 || abs(lens.place.width - place.width) > 0.5
        if grip == nil, (!hasPlacedLens || rowChanged || placeChanged) {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            syncOpeningRadius(height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private func syncLens(glide shouldGlide: Bool) {
        let rects = chipRects()
        guard bounds.width > Self.inset * 2, bounds.height > Self.inset * 2,
              let selIdx = selectedIndex, rects.indices.contains(selIdx) else {
            lens.isHidden = (grip == nil)
            selectedBody.isHidden = true
            return
        }
        lens.isHidden = false
        selectedBody.isHidden = false
        let target = rects[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        if shouldGlide, !rowChanged, hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
            lens.glide(to: place, low: rects[0].minX, high: rects.last!.maxX)
        } else {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
        syncOpeningRadius(height: target.height)
    }

    /// The arrows go to the interval beside the chosen one, over those that IB does not have.
    override public func keyDown(with event: NSEvent) {
        let step: Int
        switch event.keyCode {
        case 123: step = -1
        case 124: step = 1
        default: return super.keyDown(with: event)
        }
        let chosen = chips.firstIndex(where: \.isSelected)
        var index = chosen.map { $0 + step } ?? (step > 0 ? 0 : chips.count - 1)
        while chips.indices.contains(index), !chips[index].isAvailable { index += step }
        if chips.indices.contains(index) { onSelectInterval?(chips[index].id) }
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
        lens.isPlain || theme.reduceMotion ? (0, 1) : (6, 1.3)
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
        setHovered(idx)
        let onCurrent = (idx == selectedIndex)
        let offset = onCurrent ? rects[idx].midX - pt.x : 0
        grip = Grip(pressedIndex: idx, startX: pt.x, offset: offset, moved: false, isFar: false)
        KeelPointer.cancelDrag = { [weak self] in self?.cancelGrip() ?? false }
        lens.isHidden = false
        applyHoldOpacity(held: true, animated: true)
        if !lens.isPlain {
            let target = KeelDropWay.Place(middle: rects[idx].midX, width: rects[idx].width + swell.width, height: swell.height)
            if onCurrent || selectedIndex == nil {
                lastRowMetrics = (rects[idx].minY, rects[idx].height)
                lens.put(KeelDropWay.Place(middle: rects[idx].midX, width: rects[idx].width), y: rects[idx].minY, height: rects[idx].height)
                lens.hold(at: target)
            } else {
                lens.glide(to: target, low: rects[0].minX, high: rects.last!.maxX)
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
                lens.hold(at: KeelDropWay.Place(middle: rects[selIdx].midX, width: rects[selIdx].width, height: 1))
            } else {
                lens.isHidden = true
            }
        } else {
            lens.isHidden = false
            let clamped = min(max(pt.x + g.offset, rects[0].midX), rects.last!.midX)
            let k = rects.lastIndex { $0.midX <= clamped } ?? 0
            let next = min(k + 1, rects.count - 1)
            let share = next == k ? 0 : (clamped - rects[k].midX) / max(1, rects[next].midX - rects[k].midX)
            let w = rects[k].width + (rects[next].width - rects[k].width) * share
            lens.hold(at: KeelDropWay.Place(middle: clamped, width: w + swell.width, height: swell.height))
        }
        redrawAll()
    }

    override public func mouseUp(with event: NSEvent) {
        guard let g = grip else {
            pressedIndex = nil
            return
        }
        grip = nil
        pressedIndex = nil
        KeelPointer.cancelDrag = nil
        let rects = chipRects()
        let pt = convert(event.locationInWindow, from: nil)
        let far = isFarVertically(pt)

        let chosenIndex: Int?
        if far {
            chosenIndex = nil
        } else if g.moved {
            let clamped = min(max(pt.x + g.offset, rects.first?.midX ?? 0), rects.last?.midX ?? 0)
            chosenIndex = chips.indices
                .filter { $0 < rects.count && chips[$0].isAvailable }
                .min { abs(rects[$0].midX - clamped) < abs(rects[$1].midX - clamped) }
        } else {
            chosenIndex = chipIndex(at: pt) == g.pressedIndex ? g.pressedIndex : nil
        }

        if let chosenIndex, chips.indices.contains(chosenIndex), chips[chosenIndex].isAvailable {
            let target = rects[chosenIndex]
            lens.isHidden = false
            selectedBody.isHidden = false
            lens.glide(to: KeelDropWay.Place(middle: target.midX, width: target.width), low: rects[0].minX, high: rects.last!.maxX)
            hasPlacedLens = true
            applyHoldOpacity(held: false, animated: true)
            onSelectInterval?(chips[chosenIndex].id)
        } else {
            syncLens(glide: true)
            applyHoldOpacity(held: false, animated: true)
        }
        redrawAll()
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Bar, selected capsule, lens, words, and focus ring draw in their own layered subviews.
    }

    private func drawWords(bright: Bool) {
        let rects = chipRects()
        guard !rects.isEmpty else { return }
        if bright, OffscreenRenderer.isRenderingOffscreen || window == nil {
            guard let selIdx = selectedIndex, rects.indices.contains(selIdx) else { return }
            let target = rects[selIdx]
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: target, xRadius: target.height * 0.5, yRadius: target.height * 0.5).addClip()
            drawChipLabels(rects: rects, bright: true)
            NSGraphicsContext.restoreGraphicsState()
            return
        }
        drawChipLabels(rects: rects, bright: bright)
    }

    private func drawChipLabels(rects: [CGRect], bright: Bool) {
        for (index, (chip, rect)) in zip(chips, rects).enumerated() {
            let radius = rect.height * 0.5
            if !bright, !chip.isSelected, grip == nil || lens.isPlain, chip.isAvailable {
                if pressedIndex == index, lens.isPlain {
                    KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassPress)
                } else if hoveredIndex == index, !isHeld {
                    KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassHover)
                }
            }
            let ink = bright ? theme.onTint : theme.glassInk
            let color = chip.isAvailable ? ink : theme.faint
            KeelTypography.drawSingleLine(chip.shortLabel, in: rect, font: Self.font, color: color, alignment: .center)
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
