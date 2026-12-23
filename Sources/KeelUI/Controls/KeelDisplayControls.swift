import AppKit

// MARK: - Chip With × (`chip`, `sg-chip`)

/// Filter chip or removable token chip with `×` button and `24 × 24` pt hit area (`settings.css` `.sg-chip`, `A13` item 2).
public final class KeelChip: NSView, KeelThemeable {
    public var title: String {
        didSet {
            if !hasOwnAccessibilityLabel { super.setAccessibilityLabel(title) }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isSelected: Bool {
        didSet { needsDisplay = true }
    }

    public var showsRemoveButton: Bool {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isLifted: Bool = false {
        didSet { needsDisplay = true }
    }

    public var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    public var removeAccessibilityLabel: String?

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onSelect: (() -> Void)?
    public var onRemove: (() -> Void)?

    private var isHovered = false
    private var isRemoveHovered = false
    private var hasOwnAccessibilityLabel = false
    private var trackingAreaRef: NSTrackingArea?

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
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.systemFont(ofSize: 12, weight: .medium)
        let textW = KeelTypography.measureSingleLine(title, font: font).width
        let trail: CGFloat = showsRemoveButton ? 22 : 10
        return NSSize(width: ceil(10 + textW + trail), height: 24)
    }

    public var removeHitRect: CGRect {
        guard showsRemoveButton else { return .zero }
        let x = theme.layoutDirection == .rightToLeft ? 0 : max(0, bounds.width - 24)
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
        needsDisplay = true
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let overX = showsRemoveButton && removeHitRect.contains(pt)
        if overX != isRemoveHovered {
            isRemoveHovered = overX
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        isRemoveHovered = false
        needsDisplay = true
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
            onSelect?()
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

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5

        let fill: NSColor
        let border: NSColor
        if isLifted {
            fill = theme.liftedSurface
            border = theme.accent
        } else if isSelected {
            fill = theme.selectionSoft
            border = theme.accent.withAlphaComponent(0.65)
        } else {
            fill = theme.controlSubtleFill
            border = theme.line
        }

        KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
        if isHovered && isEnabled && !isLifted {
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.hoverOverlay)
        }
        KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: isLifted ? 1.25 : 1.0, color: border)

        let alpha: CGFloat = isEnabled ? 1.0 : 0.45
        let font = KeelTypography.systemFont(ofSize: 12, weight: .medium)
        let textX: CGFloat = theme.layoutDirection == .rightToLeft ? (showsRemoveButton ? 22 : 10) : 10
        let textW = max(0, rect.width - 10 - (showsRemoveButton ? 22 : 10))
        let textRect = CGRect(x: textX, y: 0, width: textW, height: rect.height)
        KeelTypography.drawSingleLine(
            title,
            in: textRect,
            font: font,
            color: theme.text.withAlphaComponent(alpha),
            alignment: .left
        )

        if showsRemoveButton {
            let hit = removeHitRect
            let circle = hit.insetBy(dx: 4, dy: 4)
            if isRemoveHovered && isEnabled {
                KeelDrawing.fillRoundedRect(circle, radius: circle.height * 0.5, color: theme.hoverOverlay)
            }
            KeelDrawing.drawCross(
                in: circle,
                radius: 2.8,
                lineWidth: 1.3,
                color: (isRemoveHovered ? theme.text : theme.muted).withAlphaComponent(alpha)
            )
        }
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
            setAccessibilityLabel(model.text)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// True when rendered on top of an accent-filled focused table row (`portfolio.css` line 110).
    public var isOnFocusedSelectedRow: Bool {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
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
        let fontSize: CGFloat = model.isCompact || model.tone == .scannerIB ? 10.5 : 11
        let weight: NSFont.Weight = (model.tone == .warning || model.tone == .danger || model.tone == .scannerIB || model.tone == .solidTint) ? .semibold : .medium
        let font = KeelTypography.systemFont(ofSize: fontSize, weight: weight)
        let textW = KeelTypography.measureSingleLine(model.text, font: font).width
        let h: CGFloat = model.isCompact || model.tone == .scannerIB ? 16 : 20
        let pad: CGFloat = model.isCompact || model.tone == .scannerIB ? 8 : 12
        return CGSize(width: ceil(textW + pad), height: h)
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
        let radius: CGFloat = model.isCompact || model.tone == .scannerIB ? 4 : 5

        let fill: NSColor
        let fg: NSColor
        var border: NSColor?

        if isOnFocusedSelectedRow {
            fill = NSColor.white.withAlphaComponent(0.24)
            fg = NSColor.white
        } else {
            switch model.tone {
            case .neutral:
                fill = theme.controlFill
                fg = theme.text
                border = theme.line
            case .scannerIB:
                // Lighter than the popover, the sheet or the sidebar it lies on.
                fill = theme.selectedRowOverlay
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

        KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
        if let border {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 0.75, color: border)
        }

        let fontSize: CGFloat = model.isCompact || model.tone == .scannerIB ? 10.5 : 11
        let weight: NSFont.Weight = (model.tone == .warning || model.tone == .danger || model.tone == .scannerIB || model.tone == .solidTint) ? .semibold : .medium
        let font = KeelTypography.systemFont(ofSize: fontSize, weight: weight)
        KeelTypography.drawSingleLine(model.text, in: rect.insetBy(dx: 3, dy: 0), font: font, color: fg, alignment: .center)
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
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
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

    override public var intrinsicContentSize: NSSize {
        switch style {
        case .statusDot:
            return NSSize(width: 8, height: 8)
        case .neutralCount(let text), .urgentRedCount(let text):
            let font = KeelTypography.systemFont(ofSize: 10.5, weight: .semibold)
            let w = max(18, KeelTypography.measureSingleLine(text, font: font).width + 10)
            return NSSize(width: ceil(w), height: 16)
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
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.sunk)
            KeelDrawing.strokeRoundedRect(rect, radius: rect.height * 0.5, lineWidth: 0.75, color: theme.line)
            let font = KeelTypography.systemFont(ofSize: 10.5, weight: .semibold)
            KeelTypography.drawSingleLine(text, in: rect, font: font, color: theme.text, alignment: .center)
        case .urgentRedCount(let text):
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.urgentBadgeRed)
            let font = KeelTypography.systemFont(ofSize: 10.5, weight: .bold)
            KeelTypography.drawSingleLine(text, in: rect, font: font, color: .white, alignment: .center)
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
            setAccessibilityValue(value)
            needsDisplay = true
        }
    }

    public var maximum: Double {
        didSet { needsDisplay = true }
    }

    public var warningThresholdFraction: Double {
        didSet { needsDisplay = true }
    }

    public var criticalThresholdFraction: Double {
        didSet { needsDisplay = true }
    }

    public var tone: KeelMeterTone {
        didSet { needsDisplay = true }
    }

    public var captionText: String? {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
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
        return NSSize(width: 120, height: 10)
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

        let barH: CGFloat = min(10, rect.height)
        let barW = max(16, rect.width - captionW)
        let trackRect = CGRect(x: rect.minX, y: rect.midY - barH * 0.5, width: barW, height: barH)
        let radius = min(4, barH * 0.5)

        KeelDrawing.fillRoundedRect(trackRect, radius: radius, color: theme.sunk)
        KeelDrawing.strokeRoundedRect(trackRect, radius: radius, lineWidth: 0.75, color: theme.line)

        let frac = normalizedFraction
        if frac > 0 {
            let fillColor: NSColor
            switch resolvedTone {
            case .critical: fillColor = theme.danger
            case .warning: fillColor = theme.warning
            case .normal, .automatic: fillColor = theme.tint
            }
            let fillW = max(barH * 0.5, trackRect.width * frac)
            let fillRect = CGRect(x: trackRect.minX, y: trackRect.minY, width: min(trackRect.width, fillW), height: trackRect.height)
            KeelDrawing.fillRoundedRect(fillRect, radius: radius, color: fillColor)
        }

        if let captionText, !captionText.isEmpty {
            let capRect = CGRect(x: trackRect.maxX + 8, y: rect.minY, width: max(0, rect.width - trackRect.width - 8), height: rect.height)
            KeelTypography.drawSingleLine(captionText, in: capRect, font: KeelTypography.font(.subheadline), color: theme.muted, alignment: .left)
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
        return NSSize(width: size.width + 8, height: max(20, textStyle.lineHeight + 4))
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
            strokeColor = theme.rise
            softColor = theme.riseSoft
        case .fall:
            strokeColor = theme.fall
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
                strokeColor = theme.rise
                softColor = theme.riseSoft
            } else {
                strokeColor = theme.fall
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
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            actionButton.theme = theme
            needsDisplay = true
        }
    }

    public var onAction: (() -> Void)?

    private let actionButton: KeelButton

    public init(
        symbolName: String? = nil,
        title: String,
        subtitle: String,
        actionTitle: String? = nil,
        theme: KeelTheme = .default,
        onAction: (() -> Void)? = nil
    ) {
        self.symbolName = symbolName
        self.title = title
        self.subtitle = subtitle
        self.actionTitle = actionTitle
        self.theme = theme
        self.onAction = onAction
        self.actionButton = KeelButton(
            title: actionTitle ?? "",
            role: .standard,
            size: .medium,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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

    override public var intrinsicContentSize: NSSize {
        var h: CGFloat = 24
        if symbolName != nil { h += 28 }
        h += 22 + 32
        if actionTitle?.isEmpty == false { h += 34 }
        return NSSize(width: 280, height: h)
    }

    override public func layout() {
        super.layout()
        guard !actionButton.isHidden else { return }
        let btnSize = actionButton.intrinsicContentSize
        let contentH = estimatedTextBlockHeight()
        let startY = max(12, (bounds.height - (contentH + 12 + btnSize.height)) * 0.5)
        actionButton.frame = CGRect(
            x: (bounds.width - btnSize.width) * 0.5,
            y: startY + contentH + 10,
            width: btnSize.width,
            height: btnSize.height
        )
    }

    private func estimatedTextBlockHeight() -> CGFloat {
        var h: CGFloat = 0
        if symbolName != nil { h += 28 }
        h += 20
        if !subtitle.isEmpty { h += 32 }
        return h
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 16, dy: 8)
        guard rect.width > 0, rect.height > 0 else { return }

        let btnExtra: CGFloat = actionButton.isHidden ? 0 : (actionButton.intrinsicContentSize.height + 10)
        let blockH = estimatedTextBlockHeight()
        var y = max(rect.minY, (bounds.height - (blockH + btnExtra)) * 0.5)

        if let symbolName {
            let iconBox = CGRect(x: bounds.midX - 11, y: y, width: 22, height: 22)
            KeelDrawing.drawSymbol(named: symbolName, in: iconBox, pointSize: 18, color: theme.muted)
            y += 28
        }

        let titleRect = CGRect(x: rect.minX, y: y, width: rect.width, height: 20)
        KeelTypography.drawSingleLine(
            title,
            in: titleRect,
            font: KeelTypography.font(.title3, emphasized: true),
            color: theme.text,
            alignment: .center
        )
        y += 22

        if !subtitle.isEmpty {
            let subRect = CGRect(x: rect.minX, y: y, width: rect.width, height: 34)
            KeelTypography.drawWrapped(
                subtitle,
                in: subRect,
                style: .callout,
                color: theme.muted,
                alignment: .center
            )
        }
    }
}
