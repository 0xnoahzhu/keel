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

/// Programmatic AppKit push button supporting plain, bordered, primary/default, Buy/Sell, and destructive roles (`A13` item 2).
///
/// Holds no hardcoded wording: callers supply localized `title`, `accessibilityTitle`, and `disabledReason`.
public final class KeelButton: NSView, KeelThemeable {
    public var title: String {
        didSet {
            setAccessibilityLabel(resolvedAccessibilityLabel)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var leadingSymbolName: String? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var role: KeelButtonRole {
        didSet { needsDisplay = true }
    }

    public var controlSize: KeelControlSize {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            updateToolTip()
            needsDisplay = true
        }
    }

    public var isToggled: Bool {
        didSet { needsDisplay = true }
    }

    /// Off for a button that only fills in a value of a form: there Return goes on with the form, as it does in a field, and Space presses.
    public var isPressedByReturn = true

    public var disabledReason: String? {
        didSet { updateToolTip() }
    }

    public var customToolTip: String? {
        didSet { updateToolTip() }
    }

    public var accessibilityTitle: String? {
        didSet { setAccessibilityLabel(resolvedAccessibilityLabel) }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    public var onAction: (() -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    public init(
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
        self.title = title
        self.leadingSymbolName = leadingSymbolName
        self.role = role
        self.controlSize = size
        self.isEnabled = isEnabled
        self.isToggled = isToggled
        self.disabledReason = disabledReason
        self.accessibilityTitle = accessibilityTitle
        self.theme = theme
        self.onAction = onAction
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(resolvedAccessibilityLabel)
        updateToolTip()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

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
        let font = buttonFont
        let textWidth = KeelTypography.measureSingleLine(title, font: font).width
        let iconWidth: CGFloat = leadingSymbolName != nil ? (title.isEmpty ? 14 : 18) : 0
        let width = max(controlSize.height, ceil(textWidth + iconWidth + controlSize.horizontalPadding * 2))
        return NSSize(width: width, height: controlSize.height)
    }

    private var buttonFont: NSFont {
        let weight: NSFont.Weight = (role == .primary || role == .buy || role == .sell || isToggled) ? .semibold : .medium
        return KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: weight)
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
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        needsDisplay = true
    }

    override public func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        let local = convert(event.locationInWindow, from: nil)
        needsDisplay = true
        if isEnabled && bounds.contains(local) {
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

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = controlSize.cornerRadius

        let (fillColor, borderColor, fgColor) = resolvedColors()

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
            let bw: CGFloat = theme.increaseContrast ? 1.25 : 1.0
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: bw, color: borderColor)
        }
        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let contentAlpha: CGFloat = isEnabled ? 1.0 : 0.42
        let tintedFg = fgColor.withAlphaComponent(fgColor.alphaComponent * contentAlpha)
        let pad = controlSize.horizontalPadding

        if let symbol = leadingSymbolName {
            if title.isEmpty {
                let iconBox = CGRect(x: rect.midX - 7, y: rect.midY - 7, width: 14, height: 14)
                KeelDrawing.drawSymbol(named: symbol, in: iconBox, pointSize: controlSize.fontSize, color: tintedFg)
            } else {
                let iconBox = CGRect(x: rect.minX + pad, y: rect.midY - 6.5, width: 13, height: 13)
                KeelDrawing.drawSymbol(named: symbol, in: iconBox, pointSize: controlSize.fontSize - 1, color: tintedFg)
                let textRect = CGRect(
                    x: iconBox.maxX + 5,
                    y: rect.minY,
                    width: max(0, rect.maxX - pad - (iconBox.maxX + 5)),
                    height: rect.height
                )
                KeelTypography.drawSingleLine(title, in: textRect, font: buttonFont, color: tintedFg, alignment: .center)
            }
        } else {
            let textRect = rect.insetBy(dx: max(4, pad - 2), dy: 0)
            KeelTypography.drawSingleLine(title, in: textRect, font: buttonFont, color: tintedFg, alignment: .center)
        }
    }

    private func resolvedColors() -> (fill: NSColor, border: NSColor?, foreground: NSColor) {
        if !isEnabled {
            let fill: NSColor = role == .plain ? .clear : theme.controlSubtleFill
            let border: NSColor? = (role == .plain && !theme.showBorders) ? nil : theme.line.withAlphaComponent(0.5)
            return (fill, border, theme.muted)
        }

        switch role {
        case .primary:
            return (theme.tint, nil, theme.onTint)
        case .buy:
            if theme.isWindowInactive {
                return (theme.controlFill, theme.line, theme.muted)
            }
            return (theme.rise, nil, NSColor.white)
        case .sell:
            if theme.isWindowInactive {
                return (theme.controlFill, theme.line, theme.muted)
            }
            return (theme.fall, nil, NSColor.white)
        case .destructive:
            if theme.isWindowInactive {
                return (theme.controlSubtleFill, theme.line, theme.muted)
            }
            return (theme.dangerSoft, theme.danger.withAlphaComponent(0.55), theme.danger)
        case .plain:
            let fill: NSColor = isToggled ? theme.selectionSoft : .clear
            let border: NSColor? = theme.showBorders ? theme.line : nil
            let fg: NSColor = isToggled ? theme.accent : theme.text
            return (fill, border, fg)
        case .standard:
            if isToggled {
                return (theme.selectionSoft, theme.accent, theme.text)
            }
            return (theme.controlFill, theme.line, theme.text)
        }
    }
}

/// Square or circular icon-only AppKit button requiring an explicit localized VoiceOver `accessibilityTitle` (`LIQUID-GLASS-RULES.md` §3).
public final class KeelIconButton: NSView, KeelThemeable {
    public enum SizeStyle: Sendable, Hashable {
        case compact20
        case regular24
        case toolbar28

        public var dimension: CGFloat {
            switch self {
            case .compact20: return 20
            case .regular24: return 24
            case .toolbar28: return 28
            }
        }

        public var cornerRadius: CGFloat {
            switch self {
            case .compact20: return 5
            case .regular24: return 6
            case .toolbar28: return 14
            }
        }

        public var symbolPointSize: CGFloat {
            switch self {
            case .compact20: return 11.5
            case .regular24: return 13
            case .toolbar28: return 14.5
            }
        }
    }

    public var symbolName: String {
        didSet { needsDisplay = true }
    }

    public var accessibilityTitle: String {
        didSet { setAccessibilityLabel(accessibilityTitle) }
    }

    public var sizeStyle: SizeStyle {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isBordered: Bool {
        didSet { needsDisplay = true }
    }

    public var isToggled: Bool {
        didSet { needsDisplay = true }
    }

    public var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    public var badgeText: String? {
        didSet { needsDisplay = true }
    }

    public var badgeIsUrgent: Bool {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onAction: (() -> Void)?

    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    public init(
        symbolName: String,
        accessibilityTitle: String,
        sizeStyle: SizeStyle = .regular24,
        isBordered: Bool = false,
        isToggled: Bool = false,
        isEnabled: Bool = true,
        badgeText: String? = nil,
        badgeIsUrgent: Bool = false,
        toolTipText: String? = nil,
        theme: KeelTheme = .default,
        onAction: (() -> Void)? = nil
    ) {
        self.symbolName = symbolName
        self.accessibilityTitle = accessibilityTitle
        self.sizeStyle = sizeStyle
        self.isBordered = isBordered
        self.isToggled = isToggled
        self.isEnabled = isEnabled
        self.badgeText = badgeText
        self.badgeIsUrgent = badgeIsUrgent
        self.theme = theme
        self.onAction = onAction
        super.init(frame: .zero)
        self.toolTip = toolTipText ?? accessibilityTitle
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(accessibilityTitle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

    override public var intrinsicContentSize: NSSize {
        let d = max(KeelMetrics.minClickableSize, sizeStyle.dimension)
        return NSSize(width: d, height: d)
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
        onAction?()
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
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
        needsDisplay = true
    }

    /// Clicks that were made before this moment (uptime of the Mac) belong to something else and do nothing (A60).
    public var refusesClicksBefore: TimeInterval = 0

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled, event.timestamp >= refusesClicksBefore else { return }
        isPressed = true
        needsDisplay = true
    }

    override public func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        let local = convert(event.locationInWindow, from: nil)
        needsDisplay = true
        if isEnabled && bounds.contains(local) {
            onAction?()
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = sizeStyle.cornerRadius

        if isToggled {
            let pillColor = sizeStyle == .toolbar28 ? theme.glassSelectedPill : theme.selectionSoft
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: pillColor)
        } else if isBordered {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.controlFill)
        }

        if isEnabled {
            if isPressed {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.pressOverlay)
            } else if isHovered {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.hoverOverlay)
            }
        }

        if isBordered || (theme.showBorders && sizeStyle != .toolbar28) {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.line)
        }

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let baseColor: NSColor
        if sizeStyle == .toolbar28 {
            baseColor = theme.glassInk
        } else {
            baseColor = isToggled ? theme.accent : theme.text
        }
        let iconColor = isEnabled ? baseColor : theme.muted.withAlphaComponent(0.45)
        let iconBox = rect.insetBy(dx: 3, dy: 3)
        KeelDrawing.drawSymbol(
            named: symbolName,
            in: iconBox,
            pointSize: sizeStyle.symbolPointSize,
            color: iconColor
        )

        if let badgeText, !badgeText.isEmpty {
            let font = KeelTypography.systemFont(ofSize: 10, weight: .bold)
            let w = max(14, KeelTypography.measureSingleLine(badgeText, font: font).width + 7)
            let badgeRect = CGRect(
                x: max(0, rect.maxX - w + 2),
                y: rect.minY - 1,
                width: w,
                height: 14
            )
            let bg = badgeIsUrgent ? theme.urgentBadgeRed : theme.controlFill
            let fg = badgeIsUrgent ? NSColor.white : theme.text
            KeelDrawing.fillRoundedRect(badgeRect, radius: 7, color: bg)
            if !badgeIsUrgent {
                KeelDrawing.strokeRoundedRect(badgeRect, radius: 7, lineWidth: 0.75, color: theme.line)
            }
            KeelTypography.drawSingleLine(badgeText, in: badgeRect, font: font, color: fg, alignment: .center)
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
public final class KeelGlassCapsuleGroup: NSView, KeelThemeable {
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
        didSet { rebuildButtons() }
    }

    public var prominence: Prominence {
        didSet {
            glassView.kind = prominence.glassKind
            rebuildButtons()
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            glassView.theme = theme
            rebuildButtons()
        }
    }

    public var onSelect: ((String) -> Void)?

    /// The flat ground of the toolbar in place of glass (`--tb-well`, A60). A tinted group keeps its color.
    public var isFlat = false {
        didSet {
            glassView.isHidden = isFlat
            needsDisplay = true
        }
    }

    /// Clicks that were made before this moment (uptime of the Mac) belong to something else and do nothing (A60).
    public var refusesClicksBefore: TimeInterval = 0 {
        didSet { for case let button as KeelIconButton in itemViews { button.refusesClicksBefore = refusesClicksBefore } }
    }

    private let glassView: KeelGlassSurfaceView
    private var itemViews: [NSView] = []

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
        self.glassView = KeelGlassSurfaceView(
            kind: prominence.glassKind,
            cornerRadius: KeelMetrics.toolbarGroupHeight * 0.5,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(glassView)
        setAccessibilityRole(.group)
        rebuildButtons()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    public func buttonRect(for itemId: String) -> CGRect? {
        guard let idx = items.firstIndex(where: { $0.id == itemId }), idx < itemViews.count else {
            return nil
        }
        return itemViews[idx].frame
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
        for (idx, item) in items.enumerated() {
            if idx > 0 { totalWidth += gap }
            let viewWidth = idx < itemViews.count ? itemViews[idx].intrinsicContentSize.width : KeelMetrics.toolbarButtonSize
            if let title = item.title, !title.isEmpty {
                totalWidth += max(56, viewWidth)
            } else {
                totalWidth += max(KeelMetrics.toolbarButtonSize, viewWidth)
            }
        }
        return NSSize(width: ceil(totalWidth), height: KeelMetrics.toolbarGroupHeight)
    }

    override public func layout() {
        super.layout()
        glassView.frame = bounds
        let inset = KeelMetrics.toolbarGroupInset
        let gap: CGFloat = 9
        var x = inset
        let cy = bounds.height * 0.5
        for (idx, view) in itemViews.enumerated() where idx < items.count {
            let item = items[idx]
            let viewWidth = view.intrinsicContentSize.width
            let w: CGFloat
            if let title = item.title, !title.isEmpty {
                w = max(56, viewWidth)
            } else {
                w = max(KeelMetrics.toolbarButtonSize, viewWidth)
            }
            let h = KeelMetrics.toolbarButtonSize
            view.frame = CGRect(x: x, y: cy - h * 0.5, width: w, height: h)
            x += w + gap
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard isFlat else { return }
        KeelDrawing.drawFlatWell(bounds, theme: theme)
    }

    private func rebuildButtons() {
        for v in itemViews { v.removeFromSuperview() }
        itemViews.removeAll()

        for item in items {
            let itemId = item.id
            if let title = item.title, !title.isEmpty {
                let role: KeelButtonRole
                switch prominence {
                case .regular: role = .plain
                case .tintedPrimary: role = .primary
                case .tintedBuy: role = .buy
                case .tintedSell: role = .sell
                }
                let btn = KeelButton(
                    title: title,
                    leadingSymbolName: item.symbolName,
                    role: role,
                    size: .largeCapsule,
                    isEnabled: item.isEnabled,
                    isToggled: item.isToggled,
                    accessibilityTitle: item.accessibilityLabel,
                    theme: theme,
                    onAction: { [weak self] in
                        self?.onSelect?(itemId)
                    }
                )
                btn.customToolTip = item.toolTip ?? item.accessibilityLabel
                addSubview(btn)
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
                    onAction: { [weak self] in
                        self?.onSelect?(itemId)
                    }
                )
                iconBtn.refusesClicksBefore = refusesClicksBefore
                addSubview(iconBtn)
                itemViews.append(iconBtn)
            }
        }
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
    }
}
