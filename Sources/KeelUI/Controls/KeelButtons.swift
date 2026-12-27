import AppKit

/// Semantic visual role of a `KeelButton` (`GLASS-KIT.md` §4.4, `LIQUID-GLASS-RULES.md` §9–10).
public enum KeelButtonRole: String, Sendable, Hashable, Codable, CaseIterable {
    case standard
    case plain
    case primary
    case destructive
    case buy
    case sell
}

/// Whether a button stands on real macOS 27 Liquid Glass (`A132`, `A142`). By default `.primary`, `.buy`, and `.sell` are `.tinted`,
/// and every other role is `.regular`; `.none` is kept only for buttons lying on the glass of their own group.
public enum KeelButtonGlass: Sendable, Hashable {
    case none
    case regular
    case tinted
}

/// Programmatic AppKit push button supporting plain, bordered, primary/default, Buy/Sell, and destructive roles (`A13` item 2).
///
/// Holds no hardcoded wording: callers supply localized `title`, `accessibilityTitle`, and `disabledReason`.
public final class KeelButton: NSView, KeelThemeable {
    public static func defaultGlass(for role: KeelButtonRole) -> KeelButtonGlass {
        switch role {
        case .primary, .buy, .sell: return .tinted
        case .standard, .plain, .destructive: return .regular
        }
    }

    public var title: String {
        didSet {
            guard title != oldValue else { return }
            setAccessibilityLabel(resolvedAccessibilityLabel)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var leadingSymbolName: String? {
        didSet {
            guard leadingSymbolName != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var role: KeelButtonRole {
        didSet {
            guard role != oldValue else { return }
            syncGlassHierarchy()
            updateGlassBody()
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            guard controlSize != oldValue else { return }
            updateGlassBody()
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { cancelPointerState(clearHover: true) }
            updateToolTip()
            updateGlassBody()
            needsDisplay = true
        }
    }

    public var isToggled: Bool {
        didSet {
            guard isToggled != oldValue else { return }
            updateGlassBody()
            needsDisplay = true
        }
    }

    private var glassOverride: KeelButtonGlass?

    /// Whether this button stands on Liquid Glass (follows `role` by default unless explicitly set).
    public var glass: KeelButtonGlass {
        get { glassOverride ?? Self.defaultGlass(for: role) }
        set {
            let previous = glass
            glassOverride = newValue
            guard glass != previous else { return }
            syncGlassHierarchy()
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    /// The size of the title where it is not that of the control: 12 in the questions of the lock screen.
    public var titleSize: CGFloat? {
        didSet {
            guard titleSize != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// In a group of the toolbar the title lies near the ends of the capsule and is a little stronger (`.tb-btn.txt`).
    public var isInToolbarGroup = false {
        didSet {
            guard isInToolbarGroup != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// Off for a button that only fills in a value of a form: there Return goes on with the form, as it does in a field, and Space presses.
    public var isPressedByReturn = true

    public var disabledReason: String? {
        didSet {
            guard disabledReason != oldValue else { return }
            updateToolTip()
        }
    }

    public var customToolTip: String? {
        didSet {
            guard customToolTip != oldValue else { return }
            updateToolTip()
        }
    }

    public var accessibilityTitle: String? {
        didSet {
            guard accessibilityTitle != oldValue else { return }
            setAccessibilityLabel(resolvedAccessibilityLabel)
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateGlassBody()
            needsDisplay = true
        }
    }

    public var onAction: (() -> Void)?

    /// Set by `KeelGlassCapsuleGroup` when the group owns the glass body, hover glow, and focus ring.
    var suppressesOwnGround = false {
        didSet {
            if suppressesOwnGround != oldValue { needsDisplay = true }
        }
    }

    var onHoverOrPressChanged: ((Bool, Bool) -> Void)?
    var onFocusChanged: (() -> Void)?
    var spokenFrameProvider: (() -> NSRect?)?
    /// Optional pointer-guard gate from a containing `KeelPointerGuard` surface (`PLAN.md` A182).
    public var pointerGate: KeelPointerControlGate?

    /// Cancels any active pointer press (and optionally hover) visually when the containing row moves (`PLAN.md` A182).
    public func cancelActivePointerInteraction(clearHover: Bool = false) {
        cancelPointerState(clearHover: clearHover)
    }

    private var isHovered = false
    private var isPressed = false
    private var isTrackingPress = false
    private var trackingAreaRef: NSTrackingArea?
    private var glassBody: KeelGlassBody?
    private var focusOverlay: KeelPaintView?

    private static let focusPad: CGFloat = 6

    public convenience init(
        title: String,
        leadingSymbolName: String? = nil,
        role: KeelButtonRole = .standard,
        size: KeelControlSize = .medium,
        isEnabled: Bool = true,
        isToggled: Bool = false,
        disabledReason: String? = nil,
        accessibilityTitle: String? = nil,
        theme: KeelTheme = .default,
        onAction: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            leadingSymbolName: leadingSymbolName,
            role: role,
            size: size,
            isEnabled: isEnabled,
            isToggled: isToggled,
            disabledReason: disabledReason,
            accessibilityTitle: accessibilityTitle,
            theme: theme,
            glassOverride: nil,
            onAction: onAction
        )
    }

    public convenience init(
        title: String,
        leadingSymbolName: String? = nil,
        role: KeelButtonRole = .standard,
        size: KeelControlSize = .medium,
        isEnabled: Bool = true,
        isToggled: Bool = false,
        disabledReason: String? = nil,
        accessibilityTitle: String? = nil,
        theme: KeelTheme = .default,
        glass: KeelButtonGlass,
        onAction: (() -> Void)? = nil
    ) {
        self.init(
            title: title,
            leadingSymbolName: leadingSymbolName,
            role: role,
            size: size,
            isEnabled: isEnabled,
            isToggled: isToggled,
            disabledReason: disabledReason,
            accessibilityTitle: accessibilityTitle,
            theme: theme,
            glassOverride: glass,
            onAction: onAction
        )
    }

    private init(
        title: String,
        leadingSymbolName: String?,
        role: KeelButtonRole,
        size: KeelControlSize,
        isEnabled: Bool,
        isToggled: Bool,
        disabledReason: String?,
        accessibilityTitle: String?,
        theme: KeelTheme,
        glassOverride: KeelButtonGlass?,
        onAction: (() -> Void)?
    ) {
        self.title = title
        self.leadingSymbolName = leadingSymbolName
        self.role = role
        self.controlSize = size
        self.isEnabled = isEnabled
        self.isToggled = isToggled
        self.glassOverride = glassOverride
        self.disabledReason = disabledReason
        self.accessibilityTitle = accessibilityTitle
        self.theme = theme
        self.onAction = onAction
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(resolvedAccessibilityLabel)
        updateToolTip()
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerState(clearHover: clearHover) }
        syncGlassHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }
    override public func accessibilityChildren() -> [Any]? { glass == .none ? super.accessibilityChildren() : [] }

    override public func accessibilityFrame() -> NSRect {
        if let custom = spokenFrameProvider?() { return custom }
        return super.accessibilityFrame()
    }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            needsDisplay = true
            onFocusChanged?()
        }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            needsDisplay = true
            onFocusChanged?()
        }
        return ok
    }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody?.needsDisplay = true
            focusOverlay?.needsDisplay = true
        }
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutGlassParts()
    }

    override public func layout() {
        super.layout()
        layoutGlassParts()
    }

    private func layoutGlassParts() {
        guard let glassBody, let focusOverlay else { return }
        let face = controlSize.face(in: bounds)
        let valid = !face.isNull && face.width > 0 && face.height > 0
        let bodyFrame = valid ? face : .zero
        let focusFrame = valid ? face.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if glassBody.frame != bodyFrame { glassBody.frame = bodyFrame }
        if focusOverlay.frame != focusFrame { focusOverlay.frame = focusFrame }
    }

    private func syncGlassHierarchy() {
        if glass == .none {
            glassBody?.removeFromSuperview()
            focusOverlay?.removeFromSuperview()
            glassBody = nil
            focusOverlay = nil
            return
        }
        wantsLayer = true
        if glassBody == nil {
            let body = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
            body.onDraw = { [weak self] rect in self?.drawGlassContent(in: rect) }
            addSubview(body)
            glassBody = body
        }
        if focusOverlay == nil {
            let overlay = KeelPaintView()
            overlay.wantsLayer = true
            overlay.onDraw = { [weak self] rect in self?.drawGlassFocusRing(in: rect) }
            addSubview(overlay)
            focusOverlay = overlay
        }
        layoutGlassParts()
        updateGlassBody()
    }

    private func updateGlassBody() {
        guard let glassBody else { return }
        glassBody.theme = theme
        glassBody.cornerRadius = nil
        glassBody.isUsable = isEnabled
        glassBody.isFlat = glass == .tinted && role == .primary && theme.isWindowInactive
        if !isEnabled {
            glassBody.tint = nil
            glassBody.plainFill = theme.disabledGlassFill
        } else {
            switch glass {
            case .none:
                glassBody.tint = nil
                glassBody.plainFill = nil
            case .regular:
                if role == .destructive {
                    glassBody.tint = theme.isWindowInactive ? nil : theme.glassDanger
                } else if isToggled {
                    glassBody.tint = theme.isWindowInactive ? nil : theme.glassSwitchedOn
                } else {
                    glassBody.tint = nil
                }
                glassBody.plainFill = nil
            case .tinted:
                switch role {
                case .buy:
                    glassBody.tint = theme.isWindowInactive ? nil : theme.riseFill
                    glassBody.plainFill = theme.isWindowInactive ? theme.controlFill : nil
                case .sell:
                    glassBody.tint = theme.isWindowInactive ? nil : theme.fallFill
                    glassBody.plainFill = theme.isWindowInactive ? theme.controlFill : nil
                case .destructive:
                    glassBody.tint = theme.isWindowInactive ? nil : theme.dangerFill
                    glassBody.plainFill = theme.isWindowInactive ? theme.controlSubtleFill : nil
                case .primary, .standard, .plain:
                    glassBody.tint = theme.isWindowInactive ? nil : theme.tint
                    glassBody.plainFill = theme.isWindowInactive ? theme.tint : nil
                }
            }
        }
        glassBody.needsDisplay = true
        focusOverlay?.needsDisplay = true
    }

    private var resolvedAccessibilityLabel: String {
        if let accessibilityTitle, !accessibilityTitle.isEmpty {
            return accessibilityTitle
        }
        return title
    }

    private func updateToolTip() {
        if !isEnabled, let disabledReason, !disabledReason.isEmpty {
            toolTip = disabledReason
        } else {
            toolTip = customToolTip
        }
    }

    /// Invokes the button action programmatically if enabled.
    @discardableResult
    public func trigger() -> Bool {
        guard isEnabled else { return false }
        onAction?()
        return true
    }

    override public var intrinsicContentSize: NSSize {
        if title.isEmpty, leadingSymbolName != nil {
            return NSSize(width: controlSize.height, height: controlSize.height)
        }
        let font = buttonFont
        let textWidth = KeelTypography.measureSingleLine(title, font: font).width
        let iconWidth: CGFloat = leadingSymbolName != nil ? 18 : 0
        let width = max(controlSize.height, ceil(textWidth + iconWidth + horizontalPadding * 2))
        return NSSize(width: width, height: controlSize.height)
    }

    private var horizontalPadding: CGFloat {
        isInToolbarGroup ? 3 : (role == .plain && glass == .none) ? min(7, controlSize.horizontalPadding) : controlSize.horizontalPadding
    }

    private var buttonFont: NSFont {
        KeelTypography.systemFont(ofSize: titleSize ?? controlSize.fontSize, weight: isInToolbarGroup || controlSize == .extraLargeCapsule ? .medium : .regular)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    private func cancelPointerState(clearHover: Bool) {
        let had = isTrackingPress || isPressed || (clearHover && isHovered)
        isTrackingPress = false
        isPressed = false
        if clearHover { isHovered = false }
        if had {
            onHoverOrPressChanged?(isHovered, isPressed)
            needsDisplay = true
        }
    }

    override public func mouseEntered(with event: NSEvent) {
        if let pointerGate, !pointerGate.allowsHover(event.locationInWindow) { return }
        isHovered = true
        if isTrackingPress { isPressed = true }
        onHoverOrPressChanged?(isHovered, isPressed)
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        if isTrackingPress { isPressed = false }
        onHoverOrPressChanged?(isHovered, isPressed)
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled, !isHiddenOrHasHiddenAncestor else { return }
        if let pointerGate, !pointerGate.beginPress(event.locationInWindow) { return }
        isTrackingPress = true
        isHovered = true
        isPressed = true
        onHoverOrPressChanged?(isHovered, isPressed)
        needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isTrackingPress else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pointerGate?.dragPress(inside)
        if isPressed != inside || isHovered != inside {
            isHovered = inside
            isPressed = inside
            onHoverOrPressChanged?(isHovered, isPressed)
            needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard isTrackingPress else { return }
        isTrackingPress = false
        isPressed = false
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        let exposed = KeelPointer.isExposedAt(event.locationInWindow, in: self)
        let mayAct: Bool
        if let pointerGate {
            mayAct = pointerGate.endPress(event.locationInWindow, isEnabled && inside, exposed)
        } else {
            mayAct = isEnabled && inside && exposed
        }
        isHovered = inside && (pointerGate?.allowsHover(event.locationInWindow) ?? true)
        onHoverOrPressChanged?(isHovered, isPressed)
        needsDisplay = true
        if mayAct {
            onAction?()
        }
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled else {
            super.keyDown(with: event)
            return
        }
        let presses = event.keyCode == 49 || (isPressedByReturn && [36, 76].contains(event.keyCode))
        if presses, !isHiddenOrHasHiddenAncestor {
            // A key that is held down presses once: what opened a review must not go on to confirm it.
            if !event.isARepeat { onAction?() }
        } else {
            super.keyDown(with: event)
        }
    }

    override public func isAccessibilityEnabled() -> Bool { isEnabled }

    override public func accessibilityPerformPress() -> Bool {
        trigger()
    }

    private func glassForegroundColor() -> NSColor {
        if !isEnabled { return theme.disabledInk }
        switch glass {
        case .tinted:
            switch role {
            case .buy, .sell, .destructive:
                return theme.isWindowInactive ? theme.glassInk : theme.onAccent
            case .primary, .standard, .plain:
                return theme.onTint
            }
        case .regular:
            return role == .destructive ? (theme.isWindowInactive ? theme.glassInk : theme.destructiveInk) : theme.glassInk
        case .none:
            switch role {
            case .primary:
                return theme.isWindowInactive ? theme.glassInk : theme.onTint
            case .buy, .sell:
                return theme.isWindowInactive ? theme.muted : theme.onAccent
            case .destructive:
                return theme.isWindowInactive ? theme.muted : theme.destructiveInk
            case .standard, .plain:
                return theme.glassInk
            }
        }
    }

    private func drawGlassContent(in rect: CGRect) {
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if isEnabled, !theme.isWindowInactive, isHovered || isPressed {
            let glow = glass == .tinted
                ? theme.tintedGlassPointerOverlay(isPressed: isPressed)
                : theme.glassPointerOverlay(isPressed: isPressed, isPlain: glassBody?.isPlain == true)
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
        }
        drawLabelAndIcon(in: rect, foreground: glassForegroundColor())
    }

    private func drawGlassFocusRing(in rect: CGRect) {
        guard window?.firstResponder === self && isEnabled else { return }
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !face.isNull, face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard glass == .none else { return }
        let rect = controlSize.face(in: bounds)
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }

        if suppressesOwnGround {
            drawLabelAndIcon(in: rect, foreground: glassForegroundColor())
            return
        }

        let radius = rect.height * 0.5

        let (fillColor, borderColor, tintedFg) = resolvedColors()

        if fillColor != .clear {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: fillColor)
        }
        if isEnabled {
            if isPressed {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.pressOverlay)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.hoverOverlay)
            }
        }
        if let borderColor {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: isToggled ? 1 : 0.5, color: borderColor)
        }
        if let edge = role == .plain && theme.increaseContrast ? nil : theme.controlEdge {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, color: isEnabled ? edge : edge.faded(by: Self.disabledStrength))
        }
        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        drawLabelAndIcon(in: rect, foreground: tintedFg)
    }

    private func drawLabelAndIcon(in rect: CGRect, foreground: NSColor) {
        let pad = horizontalPadding

        if let symbol = leadingSymbolName {
            if title.isEmpty {
                let iconBox = CGRect(x: rect.midX - 7, y: rect.midY - 7, width: 14, height: 14)
                KeelDrawing.drawSymbol(named: symbol, in: iconBox, pointSize: controlSize.fontSize, color: foreground)
            } else {
                let iconBox = CGRect(x: rect.minX + pad, y: rect.midY - 6.5, width: 13, height: 13)
                KeelDrawing.drawSymbol(named: symbol, in: iconBox, pointSize: controlSize.fontSize - 1, color: foreground)
                let textRect = CGRect(
                    x: iconBox.maxX + 5,
                    y: rect.minY,
                    width: max(0, rect.maxX - pad - (iconBox.maxX + 5)),
                    height: rect.height
                )
                KeelTypography.drawSingleLine(title, in: textRect, font: buttonFont, color: foreground, alignment: .center)
            }
        } else {
            let insetX = min(min(pad, max(4, pad - 2)), max(0, rect.width * 0.5 - 0.5))
            let textRect = rect.insetBy(dx: insetX, dy: 0)
            guard !textRect.isNull, textRect.width > 0 else { return }
            KeelTypography.drawSingleLine(title, in: textRect, font: buttonFont, color: foreground, alignment: .center)
        }
    }

    /// How strong a button that cannot be pressed is drawn, as a whole.
    private static let disabledStrength: CGFloat = KeelTheme.disabledStrength

    /// The line is a thin one inside the edge; a button without Show Borders or more contrast has none.
    private func resolvedColors() -> (fill: NSColor, border: NSColor?, foreground: NSColor) {
        if !isEnabled {
            // The red line stays, so that one sees what the button will be.
            let line = role == .destructive ? theme.dangerFill.withAlphaComponent(0.4 * Self.disabledStrength) : nil
            return (theme.controlSubtleFill.faded(by: Self.disabledStrength), line, theme.faint.faded(by: Self.disabledStrength))
        }

        switch role {
        case .primary:
            return (theme.tint, nil, theme.onTint)
        case .buy, .sell:
            if theme.isWindowInactive { return (theme.controlFill, nil, theme.muted) }
            return (role == .buy ? theme.riseFill : theme.fallFill, nil, theme.onAccent)
        case .destructive:
            if theme.isWindowInactive { return (theme.controlSubtleFill, nil, theme.muted) }
            return (theme.dangerSoft, theme.dangerFill.withAlphaComponent(0.4), theme.destructiveInk)
        case .plain:
            return (isToggled ? theme.selectionSoft : .clear, nil, isToggled ? theme.accentInk : theme.text)
        case .standard:
            if isToggled { return (theme.selectionSoft, theme.accent.withAlphaComponent(0.55), theme.text) }
            return (theme.controlFill, nil, theme.text)
        }
    }
}

/// Draws only the symbol of a `KeelIconButton` on a layer of its own, so swinging the bell turns only its icon and never its glass.
@MainActor
private final class KeelIconGlyphView: NSView {
    static let swingKey = "keel.icon.swing"

    var onDraw: ((CGRect) -> Void)? {
        didSet { needsDisplay = true }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityChildren() -> [Any]? { [] }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }

    func swing() {
        guard let layer else { return }
        let pivotX = bounds.width * (0.5 - layer.anchorPoint.x)
        let pivotY = bounds.height * (0.2 - layer.anchorPoint.y)
        let angles: [CGFloat] = [0, 0.26, -0.22, 0.14, -0.08, 0.03, 0]
        let animation = CAKeyframeAnimation(keyPath: "transform")
        animation.values = angles.map { angle in
            var transform = CATransform3DMakeTranslation(pivotX, pivotY, 0)
            transform = CATransform3DRotate(transform, angle, 0, 0, 1)
            transform = CATransform3DTranslate(transform, -pivotX, -pivotY, 0)
            return NSValue(caTransform3D: transform)
        }
        animation.duration = 0.62
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(animation, forKey: Self.swingKey)
    }
}

/// Square or circular icon-only AppKit button requiring an explicit localized VoiceOver `accessibilityTitle` (`LIQUID-GLASS-RULES.md` §3).
public final class KeelIconButton: NSView, KeelThemeable {
    public enum SizeStyle: Sendable, Hashable {
        case compact20
        case regular24
        case medium26
        case toolbar28
        case bar30

        public var dimension: CGFloat {
            switch self {
            case .compact20: return 20
            case .regular24: return 24
            case .medium26: return KeelMetrics.controlHeightMedium
            case .toolbar28: return 28
            case .bar30: return KeelMetrics.controlHeightLarge
            }
        }

        public var cornerRadius: CGFloat {
            switch self {
            case .compact20: return 5
            case .regular24: return 6
            case .medium26: return KeelMetrics.controlHeightMedium * 0.5
            case .toolbar28: return 14
            case .bar30: return KeelMetrics.controlHeightLarge * 0.5
            }
        }

        public var symbolPointSize: CGFloat {
            switch self {
            case .compact20: return 11.5
            case .regular24, .medium26: return 13
            case .toolbar28: return 17
            case .bar30: return 13
            }
        }

        /// The box of the design's icon in such a button (`.ic.s`, `.ic`, `.tb-btn .ic`).
        var iconBox: CGFloat {
            switch self {
            case .compact20: return 13
            case .regular24, .medium26: return 16
            case .toolbar28: return 22
            case .bar30: return 18
            }
        }
    }

    public var symbolName: String {
        didSet {
            guard symbolName != oldValue else { return }
            iconGlyphView.needsDisplay = true
        }
    }

    public var accessibilityTitle: String {
        didSet {
            guard accessibilityTitle != oldValue else { return }
            setAccessibilityLabel(accessibilityTitle)
        }
    }

    public var sizeStyle: SizeStyle {
        didSet {
            guard sizeStyle != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isBordered: Bool {
        didSet {
            guard isBordered != oldValue else { return }
            if glass == .none { needsDisplay = true }
        }
    }

    public var isToggled: Bool {
        didSet {
            guard isToggled != oldValue else { return }
            updateGlassBody()
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled { cancelPointerState(clearHover: true) }
            updateGlassBody()
            needsDisplay = true
        }
    }

    /// Whether this button stands on Liquid Glass (`.regular` by default).
    public var glass: KeelButtonGlass {
        didSet {
            guard glass != oldValue else { return }
            syncGlassHierarchy()
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Explicit symbol point size override (when a 28 pt circle stands in a content bar beside 12–13 pt controls rather than the 36 pt toolbar).
    public var symbolPointSize: CGFloat? {
        didSet {
            guard symbolPointSize != oldValue else { return }
            iconGlyphView.needsDisplay = true
        }
    }

    /// Sizes the icon to `0.3 * height + 7.5` (`KeelDrawing.capsuleIconBox`), for a round button beside a segmented capsule.
    public var usesCapsuleIconSize: Bool = false {
        didSet {
            guard usesCapsuleIconSize != oldValue else { return }
            iconGlyphView.needsDisplay = true
        }
    }

    /// Optional visual circle diameter smaller than `bounds` so compact round buttons keep a `>= 28 x 28` clickable area (`A159`).
    public var visualDiameter: CGFloat? {
        didSet {
            guard visualDiameter != oldValue else { return }
            layoutIconParts()
            needsDisplay = true
        }
    }

    /// The visible circle/body rect in this button's own coordinate space (`bounds` unless `visualDiameter` insets it).
    public var visualBounds: CGRect {
        guard !bounds.isNull, bounds.width > 0, bounds.height > 0 else { return .zero }
        if let visualDiameter, visualDiameter > 0,
           visualDiameter < bounds.width || visualDiameter < bounds.height {
            let d = min(visualDiameter, min(bounds.width, bounds.height))
            return CGRect(
                x: (bounds.width - d) * 0.5,
                y: (bounds.height - d) * 0.5,
                width: d,
                height: d
            )
        }
        return bounds
    }

    /// Point size currently used to draw `symbolName`.
    public var effectiveSymbolPointSize: CGFloat {
        let boxSide = usesCapsuleIconSize ? KeelDrawing.capsuleIconBox(forHeight: visualBounds.height) : sizeStyle.iconBox
        return symbolPointSize ?? KeelDrawing.symbolPointSize(for: symbolName, box: boxSide) ?? sizeStyle.symbolPointSize
    }

    public var badgeText: String? {
        didSet {
            guard badgeText != oldValue else { return }
            syncOverlayVisibility()
            overlayView?.needsDisplay = true
        }
    }

    public var badgeIsUrgent: Bool {
        didSet {
            guard badgeIsUrgent != oldValue else { return }
            overlayView?.needsDisplay = true
        }
    }

    /// The icon in the softer colour: the cross of a note and other buttons that stay in the background.
    public let isQuiet: Bool

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateGlassBody()
            needsDisplay = true
        }
    }

    public var onAction: (() -> Void)?

    /// Set by `KeelGlassCapsuleGroup` when the group owns the glass body, badge overlay, and focus ring.
    var suppressesOwnGround = false {
        didSet { if suppressesOwnGround != oldValue { needsDisplay = true } }
    }
    var hidesOwnBadge = false {
        didSet {
            guard hidesOwnBadge != oldValue else { return }
            syncOverlayVisibility()
            needsDisplay = true
        }
    }
    var hidesOwnFocusRing = false {
        didSet { if hidesOwnFocusRing != oldValue { needsDisplay = true } }
    }
    var onHoverOrPressChanged: ((Bool, Bool) -> Void)?
    var onFocusChanged: (() -> Void)?
    var spokenFrameProvider: (() -> NSRect?)?
    /// Optional pointer-guard gate from a containing `KeelPointerGuard` surface (`PLAN.md` A182).
    public var pointerGate: KeelPointerControlGate?

    /// Cancels any active pointer press (and optionally hover) visually when the containing row moves (`PLAN.md` A182).
    public func cancelActivePointerInteraction(clearHover: Bool = false) {
        cancelPointerState(clearHover: clearHover)
    }

    /// Exposed for tests verifying that swinging the bell turns only its icon layer.
    public var iconGlyphLayer: CALayer? { iconGlyphView.layer }

    /// When true, neutral glass at rest takes a breath of red (`glassDanger`) under the pointer and while pressed (`A142`).
    public var isDestructive: Bool = false {
        didSet {
            guard isDestructive != oldValue else { return }
            updateGlassBody()
        }
    }

    private var showsDestructiveRed: Bool {
        isDestructive && isEnabled && !theme.isWindowInactive && (isHovered || isPressed)
    }

    private var isHovered = false
    private var isPressed = false
    private var isTrackingPress = false
    private var trackingAreaRef: NSTrackingArea?
    private let iconGlyphView = KeelIconGlyphView()
    private var glassBody: KeelGlassBody?
    private var overlayView: KeelPaintView?

    private static let overlayPad: CGFloat = 10

    public init(
        symbolName: String,
        accessibilityTitle: String,
        sizeStyle: SizeStyle = .regular24,
        isBordered: Bool = false,
        isToggled: Bool = false,
        isEnabled: Bool = true,
        badgeText: String? = nil,
        badgeIsUrgent: Bool = false,
        isQuiet: Bool = false,
        toolTipText: String? = nil,
        theme: KeelTheme = .default,
        glass: KeelButtonGlass = .regular,
        onAction: (() -> Void)? = nil
    ) {
        self.symbolName = symbolName
        self.accessibilityTitle = accessibilityTitle
        self.sizeStyle = sizeStyle
        self.isBordered = isBordered
        self.isToggled = isToggled
        self.isEnabled = isEnabled
        self.glass = glass
        self.badgeText = badgeText
        self.badgeIsUrgent = badgeIsUrgent
        self.isQuiet = isQuiet
        self.theme = theme
        self.onAction = onAction
        super.init(frame: .zero)
        self.toolTip = toolTipText ?? accessibilityTitle
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(accessibilityTitle)
        iconGlyphView.onDraw = { [weak self] rect in self?.drawSymbolGlyph(in: rect) }
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerState(clearHover: clearHover) }
        syncGlassHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }
    override public func accessibilityChildren() -> [Any]? { [] }

    override public func accessibilityFrame() -> NSRect {
        if let custom = spokenFrameProvider?() { return custom }
        return super.accessibilityFrame()
    }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok {
            needsDisplay = true
            onFocusChanged?()
        }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok {
            needsDisplay = true
            onFocusChanged?()
        }
        return ok
    }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody?.needsDisplay = true
            iconGlyphView.needsDisplay = true
            overlayView?.needsDisplay = true
        }
    }

    /// Swings only the icon (used by the toolbar bell); respects Reduce Motion.
    public func swingIcon() {
        guard !theme.reduceMotion, window != nil, !OffscreenRenderer.isRenderingOffscreen else { return }
        iconGlyphView.swing()
    }

    override public var intrinsicContentSize: NSSize {
        let d = max(KeelMetrics.minClickableSize, sizeStyle.dimension)
        return NSSize(width: d, height: d)
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutIconParts()
    }

    override public func layout() {
        super.layout()
        layoutIconParts()
    }

    private func layoutIconParts() {
        let valid = !bounds.isNull && bounds.width > 0 && bounds.height > 0
        let bodyFrame = valid ? visualBounds : .zero
        let glyphFrame = glass == .none ? bodyFrame : CGRect(origin: .zero, size: bodyFrame.size)
        let overlayFrame = valid ? bodyFrame.insetBy(dx: -Self.overlayPad, dy: -Self.overlayPad) : .zero
        if let glassBody, glassBody.frame != bodyFrame { glassBody.frame = bodyFrame }
        if iconGlyphView.frame != glyphFrame { iconGlyphView.frame = glyphFrame }
        if let overlayView, overlayView.frame != overlayFrame { overlayView.frame = overlayFrame }
    }

    private func syncGlassHierarchy() {
        if glass == .none {
            glassBody?.removeFromSuperview()
            glassBody = nil
            if iconGlyphView.superview !== self {
                iconGlyphView.removeFromSuperview()
                addSubview(iconGlyphView)
            }
        } else {
            wantsLayer = true
            if glassBody == nil {
                let body = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                body.onDraw = { [weak self] rect in self?.drawGlassHover(in: rect) }
                addSubview(body)
                glassBody = body
            }
            if let glassBody, iconGlyphView.superview !== glassBody.contentView {
                iconGlyphView.removeFromSuperview()
                glassBody.contentView.addSubview(iconGlyphView)
            }
        }
        syncOverlayVisibility()
        layoutIconParts()
        updateGlassBody()
    }

    private func syncOverlayVisibility() {
        let needsOverlay = glass != .none || (!hidesOwnBadge && badgeText?.isEmpty == false)
        if needsOverlay {
            wantsLayer = true
            if overlayView == nil {
                let overlay = KeelPaintView()
                overlay.wantsLayer = true
                overlay.onDraw = { [weak self] rect in self?.drawOverlay(in: rect) }
                addSubview(overlay)
                overlayView = overlay
            } else if let overlayView, overlayView.superview === self {
                // Keep overlay above body and icon.
                addSubview(overlayView, positioned: .above, relativeTo: nil)
            }
            overlayView?.frame = visualBounds.insetBy(dx: -Self.overlayPad, dy: -Self.overlayPad)
        } else {
            overlayView?.removeFromSuperview()
            overlayView = nil
        }
    }

    private func updateGlassBody() {
        guard let glassBody else { return }
        glassBody.theme = theme
        glassBody.isUsable = isEnabled
        glassBody.isFlat = glass == .tinted && theme.isWindowInactive
        if !isEnabled {
            glassBody.tint = nil
            glassBody.plainFill = theme.disabledGlassFill
        } else {
            switch glass {
            case .none:
                glassBody.tint = nil
                glassBody.plainFill = nil
            case .regular:
                if showsDestructiveRed {
                    glassBody.tint = theme.glassDanger
                } else if isToggled && !theme.isWindowInactive {
                    glassBody.tint = theme.glassSwitchedOn
                } else {
                    glassBody.tint = nil
                }
                glassBody.plainFill = nil
            case .tinted:
                glassBody.tint = theme.isWindowInactive ? nil : theme.tint
                glassBody.plainFill = theme.isWindowInactive ? theme.tint : nil
            }
        }
        glassBody.needsDisplay = true
        iconGlyphView.needsDisplay = true
        overlayView?.needsDisplay = true
    }

    @discardableResult
    public func trigger() -> Bool {
        guard isEnabled else { return false }
        onAction?()
        return true
    }

    override public func isAccessibilityEnabled() -> Bool { isEnabled }

    override public func accessibilityPerformPress() -> Bool {
        trigger()
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled, [49, 36, 76].contains(event.keyCode), !isHiddenOrHasHiddenAncestor else {
            super.keyDown(with: event)
            return
        }
        if !event.isARepeat { onAction?() }
    }

    private func cancelPointerState(clearHover: Bool) {
        let had = isTrackingPress || isPressed || (clearHover && isHovered)
        isTrackingPress = false
        isPressed = false
        if clearHover { isHovered = false }
        if had {
            if isDestructive { updateGlassBody() }
            onHoverOrPressChanged?(isHovered, isPressed)
            needsDisplay = true
        }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseEntered(with event: NSEvent) {
        if let pointerGate, !pointerGate.allowsHover(event.locationInWindow) { return }
        isHovered = true
        if isTrackingPress { isPressed = true }
        if isDestructive { updateGlassBody() }
        onHoverOrPressChanged?(isHovered, isPressed)
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        if isTrackingPress { isPressed = false }
        if isDestructive { updateGlassBody() }
        onHoverOrPressChanged?(isHovered, isPressed)
        needsDisplay = true
    }

    /// Clicks that were made before this moment (uptime of the Mac) belong to something else and do nothing (A60).
    public var refusesClicksBefore: TimeInterval = 0

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled, !isHiddenOrHasHiddenAncestor, event.timestamp >= refusesClicksBefore else { return }
        if let pointerGate, !pointerGate.beginPress(event.locationInWindow) { return }
        isTrackingPress = true
        isHovered = true
        isPressed = true
        if isDestructive { updateGlassBody() }
        onHoverOrPressChanged?(isHovered, isPressed)
        needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isTrackingPress else { return }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pointerGate?.dragPress(inside)
        if isPressed != inside || isHovered != inside {
            isHovered = inside
            isPressed = inside
            if isDestructive { updateGlassBody() }
            onHoverOrPressChanged?(isHovered, isPressed)
            needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard isTrackingPress else { return }
        isTrackingPress = false
        isPressed = false
        let local = convert(event.locationInWindow, from: nil)
        let inside = bounds.contains(local)
        let exposed = KeelPointer.isExposedAt(event.locationInWindow, in: self)
        let mayAct: Bool
        if let pointerGate {
            mayAct = pointerGate.endPress(event.locationInWindow, isEnabled && inside, exposed)
        } else {
            mayAct = isEnabled && inside && exposed
        }
        isHovered = inside && (pointerGate?.allowsHover(event.locationInWindow) ?? true)
        if isDestructive { updateGlassBody() }
        onHoverOrPressChanged?(isHovered, isPressed)
        needsDisplay = true
        if mayAct {
            onAction?()
        }
    }

    private func drawGlassHover(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0, isEnabled, !theme.isWindowInactive, isHovered || isPressed else { return }
        let radius = rect.height * 0.5
        let glow = glass == .tinted
            ? theme.tintedGlassPointerOverlay(isPressed: isPressed)
            : theme.glassPointerOverlay(isPressed: isPressed, isPlain: glassBody?.isPlain == true)
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
    }

    private func drawSymbolGlyph(in rect: CGRect) {
        guard !rect.isNull, rect.width > 6, rect.height > 6 else { return }
        let baseColor: NSColor
        if glass == .tinted {
            baseColor = theme.onTint
        } else if showsDestructiveRed {
            baseColor = theme.destructiveInk
        } else if glass == .regular || sizeStyle == .toolbar28 {
            baseColor = isQuiet && glass == .regular ? theme.glassSecondaryInk : theme.glassInk
        } else {
            baseColor = isToggled ? theme.accent : isQuiet ? theme.muted : theme.text
        }
        let iconColor = isEnabled ? baseColor : theme.disabledInk
        let iconBox = rect.insetBy(dx: 3, dy: 3)
        let boxSide = usesCapsuleIconSize ? KeelDrawing.capsuleIconBox(forHeight: rect.height) : sizeStyle.iconBox
        let pointSize = symbolPointSize ?? KeelDrawing.symbolPointSize(for: symbolName, box: boxSide) ?? sizeStyle.symbolPointSize
        KeelDrawing.drawSymbol(
            named: symbolName,
            in: iconBox,
            pointSize: pointSize,
            color: iconColor
        )
    }

    private func drawOverlay(in rect: CGRect) {
        guard rect.width > Self.overlayPad * 2, rect.height > Self.overlayPad * 2 else { return }
        let own = rect.insetBy(dx: Self.overlayPad, dy: Self.overlayPad)
        guard !own.isNull, own.width > 0, own.height > 0 else { return }
        if glass != .none, !hidesOwnFocusRing, window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(own, radius: own.height * 0.5, color: theme.focusRing)
        }
        if !hidesOwnBadge, let badgeText, !badgeText.isEmpty {
            Self.drawBadge(badgeText, urgent: badgeIsUrgent, for: own, theme: theme)
        }
    }

    static func drawBadge(_ badgeText: String, urgent: Bool, for rect: CGRect, theme: KeelTheme) {
        // It stands out of the corner of the button, and with it out of the well of the toolbar.
        let font = KeelTypography.systemFont(ofSize: 11, weight: .bold)
        let h = KeelMetrics.controlHeightMini
        let w = max(h, KeelTypography.measureSingleLine(badgeText, font: font).width + 6)
        let badgeRect = CGRect(x: rect.maxX + 6 - w, y: rect.minY - 5, width: w, height: h)
        KeelDrawing.fillRoundedRect(badgeRect, radius: h * 0.5, color: urgent ? theme.urgentBadgeRed : theme.muted)
        KeelTypography.drawSingleLine(
            badgeText, in: badgeRect, font: font, color: urgent ? .white : theme.background, alignment: .center
        )
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard glass == .none else { return }
        let rect = visualBounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = sizeStyle.cornerRadius

        if !suppressesOwnGround {
            if !isEnabled, sizeStyle != .toolbar28 {
                // Also a button without a ground has one while it cannot be used: it says that something stands here.
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.disabledGlassFill)
            } else if isToggled {
                // Only the icon is blue; the ground is that of a button that is pointed at.
                let pillColor = sizeStyle == .toolbar28 ? theme.glassSelectedPill : theme.hoverOverlay
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: pillColor)
            } else if isBordered {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.controlFill)
            }

            if isEnabled {
                let isOnGlass = sizeStyle == .toolbar28
                if isPressed {
                    KeelDrawing.fillRoundedRect(rect, radius: radius, color: isOnGlass ? theme.glassPress : theme.pressOverlay)
                } else if isHovered, isOnGlass || !isToggled {
                    KeelDrawing.fillRoundedRect(rect, radius: radius, color: isOnGlass ? theme.glassHover : theme.hoverOverlay)
                }
            }

            if sizeStyle != .toolbar28, isBordered || !theme.increaseContrast, let edge = theme.controlEdge {
                KeelDrawing.strokeRoundedRect(rect, radius: radius, color: edge)
            }
        }

        if !hidesOwnFocusRing, window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }
    }
}

/// Descriptor for a button inside a 36 pt Liquid Glass toolbar/floating capsule (`tb-group`, `MACOS27-MEASURED.md` §2).
public struct KeelGlassCapsuleItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let symbolName: String?
    public let title: String?
    public let accessibilityLabel: String
    public let toolTip: String?
    public let badgeText: String?
    public let badgeIsUrgent: Bool
    public let isToggled: Bool
    public let isEnabled: Bool

    public init(
        id: String,
        symbolName: String? = nil,
        title: String? = nil,
        accessibilityLabel: String,
        toolTip: String? = nil,
        badgeText: String? = nil,
        badgeIsUrgent: Bool = false,
        isToggled: Bool = false,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.symbolName = symbolName
        self.title = title
        self.accessibilityLabel = accessibilityLabel
        self.toolTip = toolTip
        self.badgeText = badgeText
        self.badgeIsUrgent = badgeIsUrgent
        self.isToggled = isToggled
        self.isEnabled = isEnabled
    }
}

/// Shared 36 pt Liquid Glass capsule grouping related icon buttons (e.g. `Bell + Lock`) or one prominent text action (`A13` item 2, `MACOS27-MEASURED.md` §2).
public final class KeelGlassCapsuleGroup: NSView, KeelThemeable, KeelAccessibilityHitContainer {
    public enum Prominence: Sendable, Hashable {
        case regular
        case tintedPrimary
        case tintedBuy
        case tintedSell

        var glassKind: KeelGlassKind {
            switch self {
            case .regular: return .capsule
            case .tintedPrimary: return .tintedPrimary
            case .tintedBuy: return .tintedRise
            case .tintedSell: return .tintedFall
            }
        }
    }

    public var items: [KeelGlassCapsuleItem] {
        didSet {
            guard items != oldValue else { return }
            syncButtons()
        }
    }

    public var prominence: Prominence {
        didSet {
            guard prominence != oldValue else { return }
            updateGlassBody()
            syncButtons()
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            glassBody.theme = theme
            updateGlassBody()
            for view in itemViews {
                (view as? any KeelThemeable)?.theme = theme
            }
            overlay.needsDisplay = true
        }
    }

    public var onSelect: ((String) -> Void)?

    /// Off while another glass capsule carries this group (such as a notice growing out of the bell): hides the group's own body
    /// without hiding its button or badge.
    public var showsGlassBody: Bool {
        get { glassBody.showsSurface }
        set { glassBody.showsSurface = newValue }
    }

    /// Clicks that were made before this moment (uptime of the Mac) belong to something else and do nothing (A60).
    public var refusesClicksBefore: TimeInterval = 0 {
        didSet { for case let button as KeelIconButton in itemViews { button.refusesClicksBefore = refusesClicksBefore } }
    }

    /// The Liquid Glass body carrying this capsule.
    public let glassBody: KeelGlassBody
    /// Drawn above the glass so badges (the number on the bell) and focus rings are never clipped by `NSGlassEffectView`.
    private let overlay = KeelPaintView()
    private var itemViews: [NSView] = []
    private var itemIds: [String] = []
    private var isGroupHovered = false
    private var isChildHovered = false
    private var isSinglePressed = false
    private var isTrackingSinglePress = false
    private var groupTrackingArea: NSTrackingArea?

    private static let overlayPad: CGFloat = 10

    public init(
        items: [KeelGlassCapsuleItem],
        prominence: Prominence = .regular,
        theme: KeelTheme = .default,
        onSelect: ((String) -> Void)? = nil
    ) {
        self.items = items
        self.prominence = prominence
        self.theme = theme
        self.onSelect = onSelect
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        overlay.wantsLayer = true
        glassBody.onDraw = { [weak self] rect in self?.drawSingleItemHighlight(in: rect) }
        overlay.onDraw = { [weak self] rect in self?.drawOverlay(in: rect) }
        addSubview(glassBody)
        addSubview(overlay)
        setAccessibilityRole(.group)
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelSinglePointerState(clearHover: clearHover) }
        syncButtons()
        updateGlassBody()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody.needsDisplay = true
            overlay.needsDisplay = true
        }
    }

    public func buttonRect(for itemId: String) -> CGRect? {
        guard let idx = items.firstIndex(where: { $0.id == itemId }), idx < itemViews.count else {
            return nil
        }
        return itemViews[idx].frame
    }

    /// Swings only the icon of the named item (for example `"bell"`), leaving the glass body and badge still.
    public func swingItem(id itemId: String) {
        guard let idx = items.firstIndex(where: { $0.id == itemId }),
              idx < itemViews.count,
              let iconButton = itemViews[idx] as? KeelIconButton else {
            return
        }
        iconButton.swingIcon()
    }

    /// The icon layer of the named item, if it is an icon button.
    public func iconLayer(for itemId: String) -> CALayer? {
        guard let idx = items.firstIndex(where: { $0.id == itemId }),
              idx < itemViews.count,
              let iconButton = itemViews[idx] as? KeelIconButton else {
            return nil
        }
        return iconButton.iconGlyphLayer
    }

    @discardableResult
    public func triggerItem(id: String) -> Bool {
        guard let item = items.first(where: { $0.id == id }), item.isEnabled else {
            return false
        }
        onSelect?(id)
        return true
    }

    override public var intrinsicContentSize: NSSize {
        let inset = KeelMetrics.toolbarGroupInset
        let gap: CGFloat = 9
        if items.isEmpty {
            return NSSize(width: KeelMetrics.toolbarGroupHeight, height: KeelMetrics.toolbarGroupHeight)
        }
        var totalWidth = inset * 2
        for idx in items.indices {
            if idx > 0 { totalWidth += gap }
            let viewWidth = idx < itemViews.count ? itemViews[idx].intrinsicContentSize.width : KeelMetrics.toolbarButtonSize
            totalWidth += max(KeelMetrics.toolbarButtonSize, viewWidth)
        }
        return NSSize(width: ceil(totalWidth), height: KeelMetrics.toolbarGroupHeight)
    }

    override public func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutCapsuleParts()
    }

    override public func layout() {
        super.layout()
        layoutCapsuleParts()
    }

    private func layoutCapsuleParts() {
        let valid = !bounds.isNull && bounds.width > 0 && bounds.height > 0
        let bodyFrame = valid ? bounds : .zero
        let overlayFrame = valid ? bounds.insetBy(dx: -Self.overlayPad, dy: -Self.overlayPad) : .zero
        if glassBody.frame != bodyFrame { glassBody.frame = bodyFrame }
        var overlayDirty = false
        if overlay.frame != overlayFrame {
            overlay.frame = overlayFrame
            overlayDirty = true
        }
        let inset = KeelMetrics.toolbarGroupInset
        let gap: CGFloat = 9
        var x = inset
        let cy = bounds.height * 0.5
        for (idx, view) in itemViews.enumerated() where idx < items.count {
            let w = max(KeelMetrics.toolbarButtonSize, view.intrinsicContentSize.width)
            let h = KeelMetrics.toolbarButtonSize
            let target = CGRect(x: x, y: cy - h * 0.5, width: w, height: h)
            if view.frame != target {
                view.frame = target
                overlayDirty = true
            }
            x += w + gap
        }
        if overlayDirty { overlay.needsDisplay = true }
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? KeelGlassCapsuleGroup)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    public func keelAccessibilityChild(at point: NSPoint) -> Any? {
        if items.count == 1 { return itemViews.first }
        return itemViews.first { $0.accessibilityFrame().contains(point) }
    }

    private func cancelSinglePointerState(clearHover: Bool) {
        let had = isTrackingSinglePress || isSinglePressed || (clearHover && (isGroupHovered || isChildHovered))
        isTrackingSinglePress = false
        isSinglePressed = false
        if clearHover {
            isGroupHovered = false
            isChildHovered = false
        }
        if had { glassBody.needsDisplay = true }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let groupTrackingArea { removeTrackingArea(groupTrackingArea) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        groupTrackingArea = area
    }

    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if items.count == 1, hit.isDescendant(of: glassBody.contentView) {
            return glassBody.contentView
        }
        return hit
    }

    override public func mouseEntered(with event: NSEvent) {
        guard items.count == 1 else { return }
        isGroupHovered = true
        if isTrackingSinglePress { isSinglePressed = true }
        glassBody.needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        guard items.count == 1 else { return }
        isGroupHovered = false
        isChildHovered = false
        isSinglePressed = false
        glassBody.needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        guard items.count == 1, let only = items.first else {
            super.mouseDown(with: event)
            return
        }
        guard only.isEnabled, event.timestamp >= refusesClicksBefore else { return }
        isTrackingSinglePress = true
        isSinglePressed = true
        glassBody.needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        guard items.count == 1, isTrackingSinglePress else {
            super.mouseDragged(with: event)
            return
        }
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        if isSinglePressed != inside {
            isSinglePressed = inside
            glassBody.needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard items.count == 1, let only = items.first else {
            super.mouseUp(with: event)
            return
        }
        guard isTrackingSinglePress else { return }
        isTrackingSinglePress = false
        isSinglePressed = false
        glassBody.needsDisplay = true
        if only.isEnabled, !isHiddenOrHasHiddenAncestor, bounds.contains(convert(event.locationInWindow, from: nil)) {
            onSelect?(only.id)
        }
    }

    private func updateGlassBody() {
        let usable = items.isEmpty ? true : items.contains(where: \.isEnabled)
        glassBody.isUsable = usable
        guard usable else {
            glassBody.tint = nil
            glassBody.plainFill = theme.disabledGlassFill
            return
        }
        switch prominence {
        case .regular:
            glassBody.tint = nil
            glassBody.plainFill = nil
        case .tintedPrimary:
            glassBody.tint = theme.isWindowInactive ? nil : theme.tint
            glassBody.plainFill = theme.isWindowInactive ? theme.tint : nil
        case .tintedBuy:
            glassBody.tint = theme.isWindowInactive ? nil : theme.riseFill
            glassBody.plainFill = theme.isWindowInactive ? theme.controlFill : nil
        case .tintedSell:
            glassBody.tint = theme.isWindowInactive ? nil : theme.fallFill
            glassBody.plainFill = theme.isWindowInactive ? theme.controlFill : nil
        }
        glassBody.needsDisplay = true
        overlay.needsDisplay = true
    }

    private func drawSingleItemHighlight(in rect: CGRect) {
        guard items.count == 1, let only = items.first, only.isEnabled, rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if prominence == .regular, only.isToggled {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassSelectedPill)
        }
        guard !theme.isWindowInactive, isGroupHovered || isChildHovered || isSinglePressed else { return }
        let isTinted = prominence != .regular
        let glow: NSColor
        if isSinglePressed {
            glow = isTinted ? theme.glassPressOnTint : (glassBody.isPlain ? theme.glassPress : theme.glassGlow)
        } else {
            glow = isTinted ? theme.glassGlowOnTint : theme.glassGlow
        }
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
    }

    private func drawOverlay(in rect: CGRect) {
        let pad = Self.overlayPad
        guard rect.width > pad * 2, rect.height > pad * 2 else { return }
        let own = rect.insetBy(dx: pad, dy: pad)
        guard !own.isNull, own.width > 0, own.height > 0 else { return }
        for (idx, item) in items.enumerated() where idx < itemViews.count {
            let view = itemViews[idx]
            let viewInOverlay = view.frame.offsetBy(dx: pad, dy: pad)
            if window?.firstResponder === view && item.isEnabled {
                if items.count == 1 {
                    KeelDrawing.drawFocusRing(own, radius: own.height * 0.5, color: theme.focusRing)
                } else {
                    KeelDrawing.drawFocusRing(viewInOverlay, radius: viewInOverlay.height * 0.5, color: theme.focusRing)
                }
            }
            if let badge = item.badgeText, !badge.isEmpty {
                KeelIconButton.drawBadge(badge, urgent: item.badgeIsUrgent, for: viewInOverlay, theme: theme)
            }
        }
    }

    private func roleForTitleItem() -> KeelButtonRole {
        switch prominence {
        case .regular: return .plain
        case .tintedPrimary: return .primary
        case .tintedBuy: return .buy
        case .tintedSell: return .sell
        }
    }

    private func canUpdateInPlace() -> Bool {
        guard items.count == itemViews.count, items.map(\.id) == itemIds else { return false }
        for (item, view) in zip(items, itemViews) {
            let wantsTitle = item.title?.isEmpty == false
            if wantsTitle && !(view is KeelButton) { return false }
            if !wantsTitle && !(view is KeelIconButton) { return false }
        }
        return true
    }

    /// Keeps existing button views when only labels, badges, enabled, or toggled state change so glass never flickers.
    private func syncButtons() {
        let isSingle = items.count == 1
        toolTip = isSingle ? (items[0].toolTip ?? items[0].accessibilityLabel) : nil
        if !isSingle || !items[0].isEnabled {
            cancelSinglePointerState(clearHover: !isSingle)
        }
        let singleFrameProvider: (() -> NSRect?)? = isSingle ? { [weak self] in self?.keelAccessibilityScreenFrame() } : nil
        if canUpdateInPlace() {
            for (item, view) in zip(items, itemViews) {
                if let btn = view as? KeelButton {
                    btn.title = item.title ?? ""
                    btn.leadingSymbolName = item.symbolName
                    btn.role = roleForTitleItem()
                    btn.isEnabled = item.isEnabled
                    btn.isToggled = item.isToggled
                    btn.accessibilityTitle = item.accessibilityLabel
                    btn.customToolTip = item.toolTip ?? item.accessibilityLabel
                    btn.suppressesOwnGround = true
                    btn.spokenFrameProvider = singleFrameProvider
                    btn.theme = theme
                } else if let iconBtn = view as? KeelIconButton {
                    iconBtn.symbolName = item.symbolName ?? "circle"
                    iconBtn.accessibilityTitle = item.accessibilityLabel
                    iconBtn.toolTip = item.toolTip ?? item.accessibilityLabel
                    iconBtn.isToggled = item.isToggled
                    iconBtn.isEnabled = item.isEnabled
                    iconBtn.badgeText = item.badgeText
                    iconBtn.badgeIsUrgent = item.badgeIsUrgent
                    iconBtn.suppressesOwnGround = isSingle
                    iconBtn.hidesOwnBadge = true
                    iconBtn.hidesOwnFocusRing = true
                    iconBtn.refusesClicksBefore = refusesClicksBefore
                    iconBtn.spokenFrameProvider = singleFrameProvider
                    iconBtn.theme = theme
                }
            }
            updateGlassBody()
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
            return
        }

        for v in itemViews { v.removeFromSuperview() }
        itemViews.removeAll()
        itemIds = items.map(\.id)
        cancelSinglePointerState(clearHover: true)

        for item in items {
            let itemId = item.id
            if let title = item.title, !title.isEmpty {
                let btn = KeelButton(
                    title: title,
                    leadingSymbolName: item.symbolName,
                    role: roleForTitleItem(),
                    size: .largeCapsule,
                    isEnabled: item.isEnabled,
                    isToggled: item.isToggled,
                    accessibilityTitle: item.accessibilityLabel,
                    theme: theme,
                    glass: .none,
                    onAction: { [weak self] in
                        self?.onSelect?(itemId)
                    }
                )
                btn.isInToolbarGroup = true
                btn.suppressesOwnGround = true
                btn.spokenFrameProvider = singleFrameProvider
                btn.customToolTip = item.toolTip ?? item.accessibilityLabel
                btn.onHoverOrPressChanged = { [weak self] hovered, pressed in
                    guard let self, self.items.count == 1 else { return }
                    self.isChildHovered = hovered
                    self.isSinglePressed = pressed
                    self.glassBody.needsDisplay = true
                }
                btn.onFocusChanged = { [weak self] in
                    self?.overlay.needsDisplay = true
                }
                glassBody.contentView.addSubview(btn)
                itemViews.append(btn)
            } else {
                let iconBtn = KeelIconButton(
                    symbolName: item.symbolName ?? "circle",
                    accessibilityTitle: item.accessibilityLabel,
                    sizeStyle: .toolbar28,
                    isBordered: false,
                    isToggled: item.isToggled,
                    isEnabled: item.isEnabled,
                    badgeText: item.badgeText,
                    badgeIsUrgent: item.badgeIsUrgent,
                    toolTipText: item.toolTip ?? item.accessibilityLabel,
                    theme: theme,
                    glass: .none,
                    onAction: { [weak self] in
                        self?.onSelect?(itemId)
                    }
                )
                iconBtn.suppressesOwnGround = isSingle
                iconBtn.hidesOwnBadge = true
                iconBtn.hidesOwnFocusRing = true
                iconBtn.refusesClicksBefore = refusesClicksBefore
                iconBtn.spokenFrameProvider = singleFrameProvider
                iconBtn.onHoverOrPressChanged = { [weak self] hovered, pressed in
                    guard let self, self.items.count == 1 else { return }
                    self.isChildHovered = hovered
                    self.isSinglePressed = pressed
                    self.glassBody.needsDisplay = true
                }
                iconBtn.onFocusChanged = { [weak self] in
                    self?.overlay.needsDisplay = true
                }
                glassBody.contentView.addSubview(iconBtn)
                itemViews.append(iconBtn)
            }
        }
        updateGlassBody()
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
    }
}
