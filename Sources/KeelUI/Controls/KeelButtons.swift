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

    /// The size of the title where it is not that of the control: 12 in the questions of the lock screen.
    public var titleSize: CGFloat? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// In a group of the toolbar the title lies near the ends of the capsule and is a little stronger (`.tb-btn.txt`).
    public var isInToolbarGroup = false {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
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
        let width = max(controlSize.height, ceil(textWidth + iconWidth + horizontalPadding * 2))
        return NSSize(width: width, height: controlSize.height)
    }

    private var horizontalPadding: CGFloat {
        isInToolbarGroup ? 3 : role == .plain ? min(7, controlSize.horizontalPadding) : controlSize.horizontalPadding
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
        let rect = controlSize.face(in: bounds)
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = controlSize.cornerRadius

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

        let pad = horizontalPadding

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
            let textRect = rect.insetBy(dx: min(pad, max(4, pad - 2)), dy: 0)
            KeelTypography.drawSingleLine(title, in: textRect, font: buttonFont, color: tintedFg, alignment: .center)
        }
    }

    /// How strong a button that cannot be pressed is drawn, as a whole.
    private static let disabledStrength: CGFloat = 0.6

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
            case .toolbar28: return 17
            }
        }

        /// The box of the design's icon in such a button (`.ic.s`, `.ic`, `.tb-btn .ic`).
        var iconBox: CGFloat {
            switch self {
            case .compact20: return 13
            case .regular24: return 16
            case .toolbar28: return 22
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

    /// The icon in the softer colour: the cross of a note and other buttons that stay in the background.
    public let isQuiet: Bool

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
        isQuiet: Bool = false,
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
        self.isQuiet = isQuiet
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

        if !isEnabled, sizeStyle != .toolbar28 {
            // Also a button without a ground has one while it cannot be used: it says that something stands here.
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.controlSubtleFill.faded(by: 0.6))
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

        if window?.firstResponder === self && isEnabled {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let baseColor: NSColor
        if sizeStyle == .toolbar28 {
            baseColor = theme.glassInk
        } else {
            baseColor = isToggled ? theme.accent : isQuiet ? theme.muted : theme.text
        }
        let iconColor = isEnabled ? baseColor : (sizeStyle == .toolbar28 ? theme.glassInk.faded(by: 0.38) : theme.faint.faded(by: 0.6))
        let iconBox = rect.insetBy(dx: 3, dy: 3)
        KeelDrawing.drawSymbol(
            named: symbolName,
            in: iconBox,
            pointSize: KeelDrawing.symbolPointSize(for: symbolName, box: sizeStyle.iconBox) ?? sizeStyle.symbolPointSize,
            color: iconColor
        )

        if let badgeText, !badgeText.isEmpty {
            // It stands out of the corner of the button, and with it out of the well of the toolbar.
            let font = KeelTypography.systemFont(ofSize: 10.5, weight: .bold)
            let w = max(16, KeelTypography.measureSingleLine(badgeText, font: font).width + 6)
            let badgeRect = CGRect(x: rect.maxX + 6 - w, y: rect.minY - 5, width: w, height: 16)
            KeelDrawing.fillRoundedRect(badgeRect, radius: 8, color: badgeIsUrgent ? theme.urgentBadgeRed : theme.muted)
            KeelTypography.drawSingleLine(
                badgeText, in: badgeRect, font: font, color: badgeIsUrgent ? .white : theme.background, alignment: .center
            )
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
        for idx in items.indices {
            if idx > 0 { totalWidth += gap }
            let viewWidth = idx < itemViews.count ? itemViews[idx].intrinsicContentSize.width : KeelMetrics.toolbarButtonSize
            totalWidth += max(KeelMetrics.toolbarButtonSize, viewWidth)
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
            let w = max(KeelMetrics.toolbarButtonSize, view.intrinsicContentSize.width)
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
                btn.isInToolbarGroup = true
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
