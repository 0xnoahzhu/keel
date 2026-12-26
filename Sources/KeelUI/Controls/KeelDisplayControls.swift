import AppKit

// MARK: - Chip With × (`chip`, `sg-chip`)

/// Filter chip or removable token chip with `×` button and `24 × 24` pt hit area (`settings.css` `.sg-chip`, `A13` item 2, `A142`).
/// Stands on Liquid Glass whenever it can be clicked or taken away (`showsRemoveButton`, `onSelect`, or `onRemove`).
public final class KeelChip: NSView, KeelThemeable {
    public var title: String {
        didSet {
            guard title != oldValue else { return }
            if !hasOwnAccessibilityLabel { super.setAccessibilityLabel(title) }
            invalidateIntrinsicContentSize()
            redrawFace()
        }
    }

    public var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            updateGlassBody()
            redrawFace()
        }
    }

    /// When true, `isSelected` marks keyboard focus in a reorderable strip rather than a chosen filter value:
    /// the chip keeps neutral glass and shows the focus ring instead of the accent capsule (`A142`).
    public var showsSelectionAsFocus: Bool = false {
        didSet {
            guard showsSelectionAsFocus != oldValue else { return }
            updateGlassBody()
            redrawFace()
        }
    }

    private var isChosenValue: Bool { isSelected && !showsSelectionAsFocus }

    public var showsRemoveButton: Bool {
        didSet {
            guard showsRemoveButton != oldValue else { return }
            syncGlassHierarchy()
            invalidateIntrinsicContentSize()
            redrawFace()
        }
    }

    /// Height of the chip capsule (defaults to `KeelMetrics.controlHeightSmall`; set to `KeelMetrics.controlHeightLarge` in page bars).
    public var preferredHeight: CGFloat = KeelMetrics.controlHeightSmall {
        didSet {
            guard preferredHeight != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            redrawFace()
        }
    }

    public var isLifted: Bool = false {
        didSet {
            guard isLifted != oldValue else { return }
            updateGlassBody()
            redrawFace()
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            if !isEnabled {
                isHovered = false
                isPressed = false
                isRemoveHovered = false
            }
            updateGlassBody()
            redrawFace()
        }
    }

    public var removeAccessibilityLabel: String?

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateGlassBody()
            redrawFace()
        }
    }

    public var onSelect: (() -> Void)? {
        didSet { syncGlassHierarchy() }
    }

    public var onRemove: (() -> Void)? {
        didSet { syncGlassHierarchy() }
    }

    /// True whenever the chip can be clicked or taken away (`A142`: clickable/removable chips are glass).
    public var usesGlass: Bool {
        showsRemoveButton || onSelect != nil || onRemove != nil
    }

    private var isHovered = false
    private var isPressed = false
    private var isRemoveHovered = false
    private var hasOwnAccessibilityLabel = false
    private var trackingAreaRef: NSTrackingArea?
    private var glassBody: KeelGlassBody?
    private var lens: KeelGlassLens?
    var chosenLens: KeelGlassLens? { lens }
    private var wordsOverlay: KeelPaintView?
    private var focusOverlay: KeelPaintView?

    private static let focusPad: CGFloat = KeelMetrics.focusRingPad

    public init(
        title: String,
        isSelected: Bool = false,
        showsRemoveButton: Bool = true,
        accessibilityLabel: String? = nil,
        removeAccessibilityLabel: String? = nil,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onSelect: (() -> Void)? = nil,
        onRemove: (() -> Void)? = nil
    ) {
        self.title = title
        self.isSelected = isSelected
        self.showsRemoveButton = showsRemoveButton
        self.removeAccessibilityLabel = removeAccessibilityLabel
        self.isEnabled = isEnabled
        self.theme = theme
        self.onSelect = onSelect
        self.onRemove = onRemove
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        hasOwnAccessibilityLabel = accessibilityLabel != nil
        super.setAccessibilityLabel(accessibilityLabel ?? title)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let had = self.isPressed || (clearHover && (self.isHovered || self.isRemoveHovered))
            self.isPressed = false
            if clearHover {
                self.isHovered = false
                self.isRemoveHovered = false
            }
            if had { self.redrawFace() }
        }
        syncGlassHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }
    override public func accessibilityChildren() -> [Any]? { [] }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody?.needsDisplay = true
            wordsOverlay?.needsDisplay = true
            focusOverlay?.needsDisplay = true
        }
    }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { redrawFace() }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { redrawFace() }
        return ok
    }

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutChipParts()
    }

    override public func layout() {
        super.layout()
        layoutChipParts()
    }

    private func layoutChipParts() {
        guard let glassBody, let focusOverlay else { return }
        let valid = !bounds.isNull && bounds.width > 0 && bounds.height > 0
        let bodyFrame = valid ? bounds : .zero
        let focusFrame = valid ? bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if glassBody.frame != bodyFrame { glassBody.frame = bodyFrame }
        if let wordsOverlay, wordsOverlay.frame != bodyFrame { wordsOverlay.frame = bodyFrame }
        if focusOverlay.frame != focusFrame { focusOverlay.frame = focusFrame }
        layoutChosenLens()
    }

    private func layoutChosenLens() {
        guard let lens else { return }
        let showLens = isChosenValue && !isLifted && !bounds.isNull && bounds.width > KeelMetrics.chipLensInset * 2 && bounds.height > KeelMetrics.chipLensInset * 2
        lens.isHidden = !showLens
        if showLens {
            let inset = KeelMetrics.chipLensInset
            let r = bounds.insetBy(dx: inset, dy: inset)
            lens.put(KeelDropWay.Place(middle: r.midX, width: r.width), y: r.minY, height: r.height)
        }
    }

    private func redrawFace() {
        if let glassBody {
            glassBody.needsDisplay = true
            wordsOverlay?.needsDisplay = true
            focusOverlay?.needsDisplay = true
        } else {
            needsDisplay = true
        }
    }

    private func syncGlassHierarchy() {
        if !usesGlass {
            glassBody?.removeFromSuperview()
            lens?.removeFromSuperview()
            wordsOverlay?.removeFromSuperview()
            focusOverlay?.removeFromSuperview()
            glassBody = nil
            lens = nil
            wordsOverlay = nil
            focusOverlay = nil
            needsDisplay = true
            return
        }
        wantsLayer = true
        if glassBody == nil {
            let body = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
            addSubview(body)
            glassBody = body
        }
        if lens == nil {
            let chosenLens = KeelGlassLens(theme: theme)
            chosenLens.isHidden = true
            addSubview(chosenLens)
            lens = chosenLens
        }
        if wordsOverlay == nil {
            let words = KeelPaintView()
            words.wantsLayer = true
            words.onDraw = { [weak self] rect in self?.drawGlassContent(in: rect) }
            addSubview(words)
            wordsOverlay = words
        }
        if focusOverlay == nil {
            let overlay = KeelPaintView()
            overlay.wantsLayer = true
            overlay.onDraw = { [weak self] rect in self?.drawGlassFocusRing(in: rect) }
            addSubview(overlay)
            focusOverlay = overlay
        }
        layoutChipParts()
        updateGlassBody()
    }

    private func updateGlassBody() {
        guard let glassBody else { return }
        glassBody.theme = theme
        glassBody.showsSurface = !isLifted
        glassBody.isUsable = isEnabled
        glassBody.isFlat = false
        glassBody.tintsPlainFill = false
        glassBody.tint = nil
        glassBody.plainFill = isEnabled ? nil : theme.disabledGlassFill
        if let lens {
            lens.theme = theme
            lens.isUsable = isEnabled
        }
        layoutChosenLens()
        glassBody.needsDisplay = true
        wordsOverlay?.needsDisplay = true
        focusOverlay?.needsDisplay = true
    }

    private static var chipFont: NSFont { KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize) }
    private static var chosenChipFont: NSFont { KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize, weight: .semibold) }

    override public var intrinsicContentSize: NSSize {
        let textW = KeelTypography.measureSingleLine(title, font: Self.chosenChipFont).width
        return NSSize(width: ceil(10 + textW + (showsRemoveButton ? Self.crossRoom : 10)), height: preferredHeight)
    }

    /// Behind the title of a chip that can be taken away: 2, the button of 24 with the cross in its middle, 2.
    private static let crossRoom: CGFloat = 28

    public var removeHitRect: CGRect {
        guard showsRemoveButton else { return .zero }
        let x = max(0, bounds.width - 26)
        return CGRect(x: x, y: 0, width: 24, height: bounds.height)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        redrawFace()
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let overX = showsRemoveButton && removeHitRect.contains(pt)
        if overX != isRemoveHovered {
            isRemoveHovered = overX
            redrawFace()
        }
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        isRemoveHovered = false
        redrawFace()
    }

    override public func setAccessibilityLabel(_ accessibilityLabel: String?) {
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false
        super.setAccessibilityLabel(accessibilityLabel)
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isEnabled, onSelect != nil || onRemove != nil else { return false }
        if let onSelect { onSelect() } else { onRemove?() }
        return true
    }

    override public func accessibilityPerformDelete() -> Bool {
        guard isEnabled, showsRemoveButton, let onRemove else { return false }
        onRemove()
        return true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if showsRemoveButton && removeHitRect.contains(pt) {
            onRemove?()
        } else {
            isPressed = true
            redrawFace()
            onSelect?()
        }
    }

    override public func mouseUp(with event: NSEvent) {
        if isPressed {
            isPressed = false
            redrawFace()
        }
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled else {
            super.keyDown(with: event)
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117), showsRemoveButton {
            onRemove?()
        } else if event.keyCode == 49 || event.keyCode == 36 || event.keyCode == 76 {
            onSelect?()
        } else {
            super.keyDown(with: event)
        }
    }

    private func drawGlassFocusRing(in rect: CGRect) {
        let showFocus = isEnabled && (window?.firstResponder === self || (showsSelectionAsFocus && isSelected && !isLifted))
        guard showFocus else { return }
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let face = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !face.isNull, face.width > 0, face.height > 0 else { return }
        KeelDrawing.drawFocusRing(face, radius: face.height * 0.5, color: theme.focusRing)
    }

    private func drawGlassContent(in rect: CGRect) {
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if isLifted {
            KeelDrawing.drawLifted(rect, radius: radius, theme: theme)
        } else if isEnabled, !theme.isWindowInactive, isPressed || isHovered {
            let glow = theme.glassPointerOverlay(isPressed: isPressed, isPlain: glassBody?.isPlain == true)
            let target = isChosenValue ? rect.insetBy(dx: KeelMetrics.chipLensInset, dy: KeelMetrics.chipLensInset) : rect
            KeelDrawing.fillRoundedRect(target, radius: target.height * 0.5, color: glow)
        }
        let ink = isEnabled ? theme.glassInk : theme.disabledInk
        drawChipForeground(in: rect, ink: ink)
    }

    private func drawChipForeground(in rect: CGRect, ink: NSColor) {
        let font = (isChosenValue && !isLifted) ? Self.chosenChipFont : Self.chipFont
        let cross: CGFloat = showsRemoveButton ? Self.crossRoom : 10
        let textX: CGFloat = 10
        let textRect = CGRect(x: textX, y: 0, width: max(0, rect.width - textX - cross), height: rect.height)
        KeelTypography.drawSingleLine(
            title,
            in: textRect,
            font: font,
            color: ink,
            alignment: .left
        )

        if showsRemoveButton {
            let hit = removeHitRect
            let side = min(16, min(hit.width, hit.height) - 6)
            if side > 4 {
                let circle = CGRect(x: hit.midX - side * 0.5, y: hit.midY - side * 0.5, width: side, height: side)
                if isRemoveHovered && isEnabled {
                    let hoverFill = usesGlass ? theme.glassHover : theme.hoverOverlay
                    KeelDrawing.fillRoundedRect(circle, radius: circle.height * 0.5, color: hoverFill)
                }
                KeelDrawing.drawCross(in: circle, radius: 3.1, lineWidth: 1, color: ink)
            }
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard !usesGlass else { return }
        let rect = bounds
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5

        let strength: CGFloat = isEnabled ? 1 : KeelTheme.disabledStrength
        if isLifted {
            KeelDrawing.drawLifted(rect, radius: radius, theme: theme)
        } else if isChosenValue {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.plainChoiceGround.faded(by: strength))
            let inner = rect.insetBy(dx: KeelMetrics.chipLensInset, dy: KeelMetrics.chipLensInset)
            KeelDrawing.fillRoundedRect(inner, radius: inner.height * 0.5, color: theme.glassPlainLens.faded(by: strength))
        } else {
            let fill = !isEnabled ? theme.disabledGlassFill
                : isPressed ? theme.controlTrack : isHovered ? theme.controlFill : theme.controlSubtleFill
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
            if let edge = theme.controlEdge { KeelDrawing.strokeRoundedRect(rect, radius: radius, color: edge.faded(by: strength)) }
        }
        if isEnabled, (window?.firstResponder === self || (showsSelectionAsFocus && isSelected && !isLifted)) {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let ink = isEnabled ? theme.text : theme.disabledInk
        drawChipForeground(in: rect, ink: ink)
    }
}

// MARK: - Tag (`PAPER`, `IB`, Working Order Chips, Provenance Pills)

/// Semantic tone of a `KeelTagView` (`GLASS-KIT.md` §4.4 `tag`, `portfolio.css` `.pf-chip`, `watchlist.css` `.wl-tag`).
public enum KeelTagTone: String, Sendable, Hashable, Codable, CaseIterable {
    /// Neutral provenance pill (`Today (from IBKR)`, `Recorded by Keel`, `IB statement`)
    case neutral
    /// Scanner `IB` tag (`wl-tag`)
    case scannerIB
    /// Info tag (`IB preview`, `Keel estimate`, `EXT`)
    case info
    /// Clickable working-order chip (`Sell stop 172.00`, `Buy limit 134.00`)
    case orderChip
    /// Warning tag (`PAPER`, `Frozen`, `Delayed`, `Adj`)
    case warning
    /// Danger / live tag (`LIVE`, `Rejected`)
    case danger
    /// Gain / long tag (`+5`)
    case rise
    /// Loss / short tag (`−2P`)
    case fall
    /// Solid accent pill (`W`)
    case solidTint
}

/// Value descriptor for rendering a tag standalone or inline inside a table cell/group header.
public struct KeelTagModel: Sendable, Hashable, Codable {
    public let text: String
    public let tone: KeelTagTone
    public let isCompact: Bool

    public init(text: String, tone: KeelTagTone = .neutral, isCompact: Bool = false) {
        self.text = text
        self.tone = tone
        self.isCompact = isCompact
    }
}

/// Compact semantic tag view (`PAPER`, `IB`, order chips, provenance tags; `A13` item 2).
public final class KeelTagView: NSView, KeelThemeable {
    public var model: KeelTagModel {
        didSet {
            guard model != oldValue else { return }
            setAccessibilityLabel(model.text)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// True when rendered on top of an accent-filled focused table row (`portfolio.css` line 110).
    public var isOnFocusedSelectedRow: Bool {
        didSet { if isOnFocusedSelectedRow != oldValue { needsDisplay = true } }
    }

    public var theme: KeelTheme {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    public var onClick: (() -> Void)?

    public init(
        text: String,
        tone: KeelTagTone = .neutral,
        isCompact: Bool = false,
        theme: KeelTheme = .default,
        onClick: (() -> Void)? = nil
    ) {
        self.model = KeelTagModel(text: text, tone: tone, isCompact: isCompact)
        self.isOnFocusedSelectedRow = false
        self.theme = theme
        self.onClick = onClick
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(onClick != nil ? .button : .staticText)
        setAccessibilityLabel(text)
    }

    public convenience init(
        model: KeelTagModel,
        theme: KeelTheme = .default,
        onClick: (() -> Void)? = nil
    ) {
        self.init(
            text: model.text,
            tone: model.tone,
            isCompact: model.isCompact,
            theme: theme,
            onClick: onClick
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    override public var intrinsicContentSize: NSSize {
        Self.measuredSize(for: model)
    }

    public static func measuredSize(for model: KeelTagModel) -> CGSize {
        let look = Look(model)
        let width = KeelTypography.measureSingleLine(model.text, font: look.font).width + look.spacing * CGFloat(model.text.count)
        return CGSize(width: ceil(width + look.padding * 2), height: look.height)
    }

    /// There is one size of tags; the chip of a working order is larger, because it is pressed, and `IB` beside a name is narrower.
    private struct Look {
        let font: NSFont
        let height: CGFloat, padding: CGFloat, radius: CGFloat
        /// Room between the letters of the small bold words.
        let spacing: CGFloat

        init(_ model: KeelTagModel) {
            spacing = model.tone == .orderChip ? 0 : 0.2
            if model.tone == .orderChip {
                (font, height, padding, radius) = (
                    KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize, weight: .medium),
                    KeelMetrics.controlHeightSmall,
                    8,
                    KeelMetrics.controlHeightSmall * 0.5
                )
            } else {
                let isNarrow = model.isCompact || model.tone == .scannerIB
                (font, height, padding, radius) = (
                    KeelTypography.font(.subheadline, emphasized: true),
                    isNarrow ? 16 : KeelMetrics.controlHeightMini,
                    isNarrow ? 4 : 6,
                    KeelMetrics.controlRadiusMini
                )
            }
        }
    }

    override public func mouseDown(with event: NSEvent) {
        if let onClick {
            onClick()
        } else {
            super.mouseDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        Self.draw(
            model: model,
            in: bounds,
            theme: theme,
            isOnFocusedSelectedRow: isOnFocusedSelectedRow
        )
    }

    public static func draw(
        model: KeelTagModel,
        in rect: CGRect,
        theme: KeelTheme,
        isOnFocusedSelectedRow: Bool = false
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        let look = Look(model)
        let fill: NSColor
        let fg: NSColor

        if isOnFocusedSelectedRow {
            // A tag sinks into the blue of the chosen row; the chip of an order is a button and stands out of it.
            fill = model.tone == .orderChip ? NSColor.white.withAlphaComponent(0.24) : NSColor.black.withAlphaComponent(0.16)
            fg = NSColor.white
        } else {
            switch model.tone {
            case .neutral, .scannerIB:
                fill = theme.controlFill
                fg = theme.text
            case .info, .orderChip:
                fill = theme.accentSoft
                fg = theme.accentInk
            case .warning:
                fill = theme.warningSoft
                fg = theme.warning
            case .danger:
                fill = theme.dangerSoft
                fg = theme.danger
            case .rise:
                fill = theme.riseSoft
                fg = theme.rise
            case .fall:
                fill = theme.fallSoft
                fg = theme.fall
            case .solidTint:
                fill = theme.tint
                fg = theme.onTint
            }
        }

        KeelDrawing.fillRoundedRect(rect, radius: look.radius, color: fill)
        KeelTypography.drawSingleLine(
            model.text, in: rect.insetBy(dx: 2, dy: 0), font: look.font, color: fg, alignment: .center, letterSpacing: look.spacing
        )
    }
}

// MARK: - Badge (`badge`, `tb-badge`, `dot`)

/// Presentation style for `KeelBadgeView` (`GLASS-KIT.md` §4.4, `notifications.css`).
public enum KeelBadgeStyle: Sendable, Hashable {
    case neutralCount(String)
    case urgentRedCount(String)
    case statusDot(KeelTextTone)
}

/// Count pill or semantic status dot (`A13` item 2).
public final class KeelBadgeView: NSView, KeelThemeable {
    public var style: KeelBadgeStyle {
        didSet {
            guard style != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    public init(
        style: KeelBadgeStyle,
        accessibilityLabel: String? = nil,
        theme: KeelTheme = .default
    ) {
        self.style = style
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    private static var countFont: NSFont {
        KeelTypography.systemFont(ofSize: KeelControlSize.mini.fontSize, weight: .semibold)
    }

    override public var intrinsicContentSize: NSSize {
        switch style {
        case .statusDot:
            return NSSize(width: 8, height: 8)
        case .neutralCount(let text), .urgentRedCount(let text):
            let h = KeelMetrics.controlHeightMini
            let w = max(h, KeelTypography.measureSingleLine(text, font: Self.countFont).width + 10)
            return NSSize(width: ceil(w), height: h)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        switch style {
        case .statusDot(let tone):
            let d = min(rect.width, rect.height)
            let dotRect = CGRect(x: rect.midX - d * 0.5, y: rect.midY - d * 0.5, width: d, height: d)
            KeelDrawing.fillRoundedRect(dotRect, radius: d * 0.5, color: theme.color(for: tone))
        case .neutralCount(let text):
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.controlFill)
            KeelTypography.drawSingleLine(text, in: rect, font: Self.countFont, color: theme.text, alignment: .center)
        case .urgentRedCount(let text):
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.urgentBadgeRed)
            KeelTypography.drawSingleLine(text, in: rect, font: Self.countFont, color: .white, alignment: .center)
        }
    }
}

// MARK: - Meter (`lvl` / Data Budget & Margin Cushion Bars)

/// Threshold tone for `KeelMeterView` (`MACOS27-MEASURED.md` Note 1: normal fills with `--tint`, never green).
public enum KeelMeterTone: String, Sendable, Hashable, Codable, CaseIterable {
    case automatic
    case normal
    case warning
    case critical
}

/// Capacity level indicator bar for IB Data Budget meters and Margin Cushion (`settings-connection-budget-dark.png`, `shell-portfolio-dark.png`, `A13` item 2).
public final class KeelMeterView: NSView, KeelThemeable {
    public var value: Double {
        didSet {
            guard value != oldValue else { return }
            setAccessibilityValue(value)
            needsDisplay = true
        }
    }

    public var maximum: Double {
        didSet { if maximum != oldValue { needsDisplay = true } }
    }

    public var warningThresholdFraction: Double {
        didSet { if warningThresholdFraction != oldValue { needsDisplay = true } }
    }

    public var criticalThresholdFraction: Double {
        didSet { if criticalThresholdFraction != oldValue { needsDisplay = true } }
    }

    public var tone: KeelMeterTone {
        didSet { if tone != oldValue { needsDisplay = true } }
    }

    public var captionText: String? {
        didSet {
            guard captionText != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// The colour of the word beside the bar; without it the word is quiet.
    public var captionTone: KeelMeterTone? {
        didSet { if captionTone != oldValue { needsDisplay = true } }
    }

    public var theme: KeelTheme {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    public init(
        value: Double,
        maximum: Double = 100.0,
        warningThresholdFraction: Double = 0.75,
        criticalThresholdFraction: Double = 0.90,
        tone: KeelMeterTone = .automatic,
        captionText: String? = nil,
        accessibilityLabel: String? = nil,
        theme: KeelTheme = .default
    ) {
        self.value = value
        self.maximum = maximum
        self.warningThresholdFraction = warningThresholdFraction
        self.criticalThresholdFraction = criticalThresholdFraction
        self.tone = tone
        self.captionText = captionText
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
        setAccessibilityValue(value)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    public var normalizedFraction: CGFloat {
        guard maximum > 0, value.isFinite else { return 0 }
        return CGFloat(min(1.0, max(0.0, value / maximum)))
    }

    public var resolvedTone: KeelMeterTone {
        guard tone == .automatic else { return tone }
        let f = Double(normalizedFraction)
        if f >= criticalThresholdFraction { return .critical }
        if f >= warningThresholdFraction { return .warning }
        return .normal
    }

    override public var intrinsicContentSize: NSSize {
        if let captionText, !captionText.isEmpty {
            let font = KeelTypography.font(.subheadline)
            let w = KeelTypography.measureSingleLine(captionText, font: font).width
            return NSSize(width: ceil(120 + 8 + w), height: 16)
        }
        return NSSize(width: 120, height: 16)
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let captionW: CGFloat
        if let captionText, !captionText.isEmpty {
            captionW = KeelTypography.measureSingleLine(captionText, font: KeelTypography.font(.subheadline)).width + 8
        } else {
            captionW = 0
        }

        let barH: CGFloat = min(16, rect.height)
        let barW = max(16, rect.width - captionW)
        let trackRect = CGRect(x: rect.minX, y: rect.midY - barH * 0.5, width: barW, height: barH)
        KeelDrawing.drawMeter(trackRect, fraction: normalizedFraction, tone: resolvedTone, theme: theme)

        if let captionText, !captionText.isEmpty {
            let capRect = CGRect(x: trackRect.maxX + 8, y: rect.minY, width: max(0, rect.width - trackRect.width - 8), height: rect.height)
            let ink: NSColor = switch captionTone {
            case .critical: theme.danger
            case .warning: theme.warning
            default: theme.muted
            }
            KeelTypography.drawSingleLine(captionText, in: capRect, font: KeelTypography.font(.subheadline), color: ink, alignment: .left)
        }
    }
}

// MARK: - Value Label That Flashes On a Tick (`wl-last`)

/// Price tick movement direction driving `KeelFlashingValueLabel`.
public enum KeelTickDirection: String, Sendable, Hashable, Codable {
    case up
    case down
    case unchanged
}

/// Tabular numeric readout label that flashes subtle rise/fall background on price ticks (`watchlist.css` `.wl-last`, `LIQUID-GLASS-RULES.md` §7, `A13` item 2).
///
/// Flash animation is automatically suppressed when `theme.reduceMotion` is `true`.
public final class KeelFlashingValueLabel: NSView, KeelThemeable {
    public var text: String {
        didSet {
            setAccessibilityValue(text)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var textStyle: KeelTextStyle {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var emphasized: Bool {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var tone: KeelTextTone {
        didSet { needsDisplay = true }
    }

    public var alignment: NSTextAlignment {
        didSet { needsDisplay = true }
    }

    public var isFrozen: Bool {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet {
            if theme.reduceMotion {
                cancelFlash()
            }
            needsDisplay = true
        }
    }

    /// Current flash direction when active (`nil` at rest).
    public private(set) var activeFlashDirection: KeelTickDirection?
    /// Remaining flash opacity factor (`0.0 ... 1.0`).
    public private(set) var flashIntensity: CGFloat = 0

    private var fadeTask: Task<Void, Never>?

    public init(
        text: String,
        style: KeelTextStyle = .body,
        emphasized: Bool = false,
        tone: KeelTextTone = .primary,
        alignment: NSTextAlignment = .right,
        isFrozen: Bool = false,
        accessibilityLabel: String? = nil,
        theme: KeelTheme = .default
    ) {
        self.text = text
        self.textStyle = style
        self.emphasized = emphasized
        self.tone = tone
        self.alignment = alignment
        self.isFrozen = isFrozen
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
        setAccessibilityValue(text)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    isolated deinit {
        fadeTask?.cancel()
    }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.font(textStyle, emphasized: emphasized, tabularDigits: true)
        let size = KeelTypography.measureSingleLine(text, font: font)
        return NSSize(width: size.width + 8, height: max(KeelMetrics.controlHeightMini, textStyle.lineHeight + 4))
    }

    /// Updates `text` and triggers a tick flash (unless `direction == .unchanged` or `theme.reduceMotion` is true).
    public func updateValue(_ newText: String, tickDirection: KeelTickDirection) {
        text = newText
        triggerFlash(tickDirection, animated: window != nil)
    }

    /// Triggers or sets a tick flash state. When `animated` is false (e.g. offscreen snapshot/test), holds `intensity` deterministically.
    public func triggerFlash(_ direction: KeelTickDirection, intensity: CGFloat = 1.0, animated: Bool = false) {
        fadeTask?.cancel()
        fadeTask = nil

        guard !theme.reduceMotion, direction != .unchanged, intensity > 0 else {
            activeFlashDirection = nil
            flashIntensity = 0
            needsDisplay = true
            return
        }

        activeFlashDirection = direction
        flashIntensity = min(1.0, max(0.0, intensity))
        needsDisplay = true

        guard animated else { return }
        let start = ProcessInfo.processInfo.systemUptime
        let duration = theme.tickFlashDuration
        fadeTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled, let self else { return }
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                if elapsed >= duration {
                    self.cancelFlash()
                    return
                }
                let progress = CGFloat(1.0 - elapsed / duration)
                self.flashIntensity = progress * progress
                self.needsDisplay = true
            }
        }
    }

    public func cancelFlash() {
        fadeTask?.cancel()
        fadeTask = nil
        activeFlashDirection = nil
        flashIntensity = 0
        needsDisplay = true
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        if !theme.reduceMotion,
           let dir = activeFlashDirection,
           flashIntensity > 0.01 {
            let baseColor: NSColor?
            switch dir {
            case .up: baseColor = theme.riseSoft
            case .down: baseColor = theme.fallSoft
            case .unchanged: baseColor = nil
            }
            if let baseColor {
                let c = baseColor.withAlphaComponent(baseColor.alphaComponent * flashIntensity)
                KeelDrawing.fillRoundedRect(rect, radius: 4, color: c)
            }
        }

        let font = KeelTypography.font(textStyle, emphasized: emphasized, tabularDigits: true)
        let baseFg = theme.color(for: tone)
        let fg = isFrozen ? baseFg.withAlphaComponent(baseFg.alphaComponent * 0.55) : baseFg
        KeelTypography.drawSingleLine(text, in: rect.insetBy(dx: 4, dy: 0), font: font, color: fg, alignment: alignment)
    }
}

// MARK: - Sparkline (`KeelSparklineView`)

/// Semantic color mode for `KeelSparklineView`.
public enum KeelSparklineTone: Sendable, Hashable {
    case autoFromReference
    case rise
    case fall
    case accent
    case neutral
}

/// Core Graphics sparkline for the Market Strip, Gallery tiles, Charts 5–16 grid, and alert previews (`A13` item 2).
public final class KeelSparklineView: NSView, KeelThemeable {
    public var values: [Double] {
        didSet { needsDisplay = true }
    }

    public var referenceValue: Double? {
        didSet { needsDisplay = true }
    }

    public var tone: KeelSparklineTone {
        didSet { needsDisplay = true }
    }

    public var lineWidth: CGFloat {
        didSet { needsDisplay = true }
    }

    public var showsAreaFill: Bool {
        didSet { needsDisplay = true }
    }

    public var showsEndDot: Bool {
        didSet { needsDisplay = true }
    }

    public var isFrozen: Bool {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public init(
        values: [Double],
        referenceValue: Double? = nil,
        tone: KeelSparklineTone = .autoFromReference,
        lineWidth: CGFloat = 1.5,
        showsAreaFill: Bool = true,
        showsEndDot: Bool = false,
        isFrozen: Bool = false,
        accessibilityLabel: String? = nil,
        theme: KeelTheme = .default
    ) {
        self.values = values
        self.referenceValue = referenceValue
        self.tone = tone
        self.lineWidth = lineWidth
        self.showsAreaFill = showsAreaFill
        self.showsEndDot = showsEndDot
        self.isFrozen = isFrozen
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(accessibilityLabel != nil)
        setAccessibilityRole(.image)
        if let accessibilityLabel {
            setAccessibilityLabel(accessibilityLabel)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 96, height: 28)
    }

    override public func draw(_ dirtyRect: NSRect) {
        let finite = values.filter(\.isFinite)
        let plot = bounds.insetBy(dx: 2, dy: 3)
        guard plot.width > 1, plot.height > 1, !finite.isEmpty else { return }

        var lo = finite.min() ?? 0
        var hi = finite.max() ?? 0
        if let ref = referenceValue, ref.isFinite {
            lo = min(lo, ref)
            hi = max(hi, ref)
        }
        let span = hi - lo

        func yFor(_ v: Double) -> CGFloat {
            guard span > 1e-9 else { return plot.midY }
            let norm = (v - lo) / span
            return plot.maxY - CGFloat(norm) * plot.height
        }

        let points: [CGPoint]
        if finite.count == 1 {
            let y = yFor(finite[0])
            points = [CGPoint(x: plot.minX, y: y), CGPoint(x: plot.maxX, y: y)]
        } else {
            let countMinusOne = CGFloat(finite.count - 1)
            points = finite.enumerated().map { idx, val in
                let x = plot.minX + (CGFloat(idx) / countMinusOne) * plot.width
                return CGPoint(x: x, y: yFor(val))
            }
        }

        let alphaFactor: CGFloat = isFrozen ? 0.55 : 1.0

        if let ref = referenceValue, ref.isFinite {
            let refY = yFor(ref)
            let refPath = NSBezierPath()
            refPath.lineWidth = 1.0
            let pattern: [CGFloat] = [3, 3]
            refPath.setLineDash(pattern, count: 2, phase: 0)
            refPath.move(to: CGPoint(x: plot.minX, y: refY))
            refPath.line(to: CGPoint(x: plot.maxX, y: refY))
            theme.muted.withAlphaComponent(0.45 * alphaFactor).setStroke()
            refPath.stroke()
        }

        let strokeColor: NSColor
        let softColor: NSColor
        switch tone {
        case .rise:
            strokeColor = theme.riseFill
            softColor = theme.riseSoft
        case .fall:
            strokeColor = theme.fallFill
            softColor = theme.fallSoft
        case .accent:
            strokeColor = theme.accent
            softColor = theme.accentSoft
        case .neutral:
            strokeColor = theme.muted
            softColor = theme.sunk
        case .autoFromReference:
            let base = (referenceValue?.isFinite == true ? referenceValue : finite.first) ?? finite[0]
            let last = finite[finite.count - 1]
            if last >= base {
                strokeColor = theme.riseFill
                softColor = theme.riseSoft
            } else {
                strokeColor = theme.fallFill
                softColor = theme.fallSoft
            }
        }

        if showsAreaFill, points.count >= 2 {
            let area = NSBezierPath()
            area.move(to: CGPoint(x: points[0].x, y: plot.maxY))
            for pt in points { area.line(to: pt) }
            area.line(to: CGPoint(x: points[points.count - 1].x, y: plot.maxY))
            area.close()
            softColor.withAlphaComponent(softColor.alphaComponent * 0.65 * alphaFactor).setFill()
            area.fill()
        }

        let linePath = NSBezierPath()
        linePath.lineWidth = lineWidth
        linePath.lineJoinStyle = .round
        linePath.lineCapStyle = .round
        linePath.move(to: points[0])
        for pt in points.dropFirst() {
            linePath.line(to: pt)
        }
        strokeColor.withAlphaComponent(alphaFactor).setStroke()
        linePath.stroke()

        if showsEndDot, let end = points.last {
            let dotRect = CGRect(x: end.x - 2.5, y: end.y - 2.5, width: 5, height: 5)
            KeelDrawing.fillRoundedRect(dotRect, radius: 2.5, color: strokeColor.withAlphaComponent(alphaFactor))
        }
    }
}

// MARK: - Empty State (`empty`)

/// Structured empty-state view explaining what belongs in a pane and offering the primary next step (`LIQUID-GLASS-RULES.md` §7, `GLASS-KIT.md` §4.5, `A13` item 2).
///
/// Holds no hardcoded wording: callers pass localized `title`, `subtitle`, and optional `actionTitle`.
public final class KeelEmptyStateView: NSView, KeelThemeable {
    public var symbolName: String? {
        didSet { needsDisplay = true }
    }

    public var title: String {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var subtitle: String {
        didSet {
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var actionTitle: String? {
        didSet {
            updateActionButton()
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            actionButton.theme = theme
            needsDisplay = true
        }
    }

    public var onAction: (() -> Void)?

    /// How the title is written: like the head of a page, or larger and light where the page is a wall of tiles.
    public enum TitleStyle: Sendable, Hashable {
        case head
        case large
    }

    public let titleStyle: TitleStyle
    private let actionButton: KeelButton

    public init(
        symbolName: String? = nil,
        title: String,
        subtitle: String,
        titleStyle: TitleStyle = .head,
        actionTitle: String? = nil,
        theme: KeelTheme = .default,
        onAction: (() -> Void)? = nil
    ) {
        self.symbolName = symbolName
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.titleStyle = titleStyle
        self.theme = theme
        self.onAction = onAction
        self.actionButton = KeelButton(
            title: actionTitle ?? "",
            role: .standard,
            size: titleStyle == .large ? .small : .medium,
            theme: theme
        )
        super.init(frame: .zero)
        actionButton.onAction = { [weak self] in
            self?.onAction?()
        }
        addSubview(actionButton)
        updateActionButton()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    private func updateActionButton() {
        if let actionTitle, !actionTitle.isEmpty {
            actionButton.title = actionTitle
            actionButton.isHidden = false
        } else {
            actionButton.isHidden = true
        }
    }

    private static let gap: CGFloat = 6
    private static let iconHeight: CGFloat = 22

    private var titleHeight: CGFloat {
        titleStyle == .large ? KeelTextStyle.title3.lineHeight : KeelTextStyle.headline.lineHeight
    }

    private func subtitleHeight(forWidth width: CGFloat) -> CGFloat {
        guard !subtitle.isEmpty, width > 0 else { return 0 }
        return ceil((subtitle as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .body, color: theme.muted, alignment: .center, lineBreakMode: .byWordWrapping)
        ).height)
    }

    /// Icon, title, sentence and button, 6 below each other, together in the middle of the view.
    private func parts(in size: CGSize) -> (icon: CGRect, title: CGRect, subtitle: CGRect, button: CGRect) {
        let width = max(0, size.width - 32)
        let button = actionButton.isHidden ? .zero : actionButton.intrinsicContentSize
        let heights = [symbolName == nil ? 0 : Self.iconHeight, titleHeight, subtitleHeight(forWidth: width), button.height]
        let whole = heights.reduce(0, +) + Self.gap * CGFloat(heights.count { $0 > 0 } - 1)
        var y = max(8, ((size.height - whole) * 0.5).rounded(.down)), places: [CGRect] = []
        for height in heights {
            places.append(CGRect(x: 16, y: y, width: width, height: height))
            if height > 0 { y += height + Self.gap }
        }
        let buttonX = ((size.width - button.width) * 0.5).rounded(.down)
        return (places[0], places[1], places[2], CGRect(origin: CGPoint(x: buttonX, y: places[3].minY), size: button))
    }

    override public var intrinsicContentSize: NSSize {
        let parts = parts(in: CGSize(width: 280, height: 0))
        return NSSize(width: 280, height: max(parts.title.maxY, parts.subtitle.maxY, parts.button.maxY) + 16)
    }

    override public func layout() {
        super.layout()
        if !actionButton.isHidden { actionButton.frame = parts(in: bounds.size).button }
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 32, bounds.height > 0 else { return }
        let parts = parts(in: bounds.size)
        if let symbolName {
            KeelDrawing.drawSymbol(named: symbolName, in: parts.icon, pointSize: 18, color: theme.muted)
        }
        KeelTypography.drawSingleLine(
            title, in: parts.title,
            font: titleStyle == .large ? KeelTypography.font(.title3) : KeelTypography.font(.headline),
            color: theme.muted, alignment: .center
        )
        if !subtitle.isEmpty {
            KeelTypography.drawWrapped(subtitle, in: parts.subtitle, style: .body, color: theme.muted, alignment: .center)
        }
    }
}
