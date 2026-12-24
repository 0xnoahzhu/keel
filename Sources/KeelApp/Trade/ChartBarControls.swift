import AppKit
import KeelCore
import KeelDomain
import KeelUI

// MARK: - The small controls of the chart (`.btn.sm`, `.pull.sm`, `.seg.sm`)

/// What the small controls in the head and the bar of the chart have in common: 20 pt high, no line around them,
/// lighter under the pointer, pressed as long as the button of the mouse is down. They act when it is let go over
/// them, and by Space when Tab has put the keyboard on them.
@MainActor
public class ChartBarControl: KeelFlippedView, KeelThemeable {
    public var title: String {
        didSet {
            guard title != oldValue else { return }
            setAccessibilityLabel(title)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isEnabled: Bool = true {
        didSet {
            setAccessibilityEnabled(isEnabled)
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var action: (() -> Void)?
    /// It shows something that is open: it keeps the look of being pressed.
    public var isShowingOpen = false {
        didSet { if isShowingOpen != oldValue { needsDisplay = true } }
    }

    /// Space, and the keys that a control adds to it.
    fileprivate var pressingKeyCodes: Set<UInt16> { [49] }
    fileprivate private(set) var isHovered = false
    fileprivate private(set) var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    fileprivate init(title: String, role: NSAccessibility.Role, theme: KeelTheme) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(role)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { isEnabled && !isBeingClicked }

    override public func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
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

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        isPressed = true
        needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isPressed else { return }
        let isOver = bounds.contains(convert(event.locationInWindow, from: nil))
        guard isOver != isHovered else { return }
        isHovered = isOver
        needsDisplay = true
    }

    override public func mouseUp(with event: NSEvent) {
        guard isPressed else { return }
        isPressed = false
        needsDisplay = true
        if isEnabled, bounds.contains(convert(event.locationInWindow, from: nil)) { action?() }
    }

    override public func keyDown(with event: NSEvent) {
        guard isEnabled, pressingKeyCodes.contains(event.keyCode), !isHiddenOrHasHiddenAncestor else { return super.keyDown(with: event) }
        // A key that is held down presses once.
        if !event.isARepeat { action?() }
    }

    fileprivate func drawGround(fill: NSColor) {
        let alpha: CGFloat = isEnabled ? 1 : 0.42
        ChartButtonLook.drawGround(
            bounds, fill: fill.withAlphaComponent(fill.alphaComponent * alpha), isHovered: isHovered && isEnabled,
            isPressed: (isPressed && isHovered) || isShowingOpen, theme: theme
        )
        if window?.firstResponder === self, isEnabled {
            KeelDrawing.drawFocusRing(bounds, radius: ChartButtonLook.radius, color: theme.focusRing)
        }
    }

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

    override public func draw(_ dirtyRect: NSRect) {
        drawGround(fill: theme.controlFill)
        let left = ChartButtonLook.padding
        KeelDrawing.drawSymbol(
            named: "bell", in: CGRect(x: left, y: bounds.midY - 6, width: 12, height: 12), pointSize: 10.5, weight: .regular, color: ink(theme.warningFill)
        )
        KeelTypography.drawSingleLine(
            title, in: CGRect(x: left + 17, y: 0, width: max(0, bounds.width - left - 17 - 4), height: bounds.height), font: Self.font, color: ink(theme.text)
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

    override public func draw(_ dirtyRect: NSRect) {
        drawGround(fill: theme.controlFill)
        KeelTypography.drawSingleLine(title, in: bounds, font: Self.font, color: theme.warning, alignment: .center)
    }
}

/// `More`, `Indicators`, `Measure`, `Patterns`: a title and one chevron.
@MainActor
public final class CompactToolbarPullDownButton: ChartBarControl {
    public var isTintedActive: Bool = false {
        didSet { needsDisplay = true }
    }

    public var onPress: (() -> Void)? {
        get { action }
        set { action = newValue }
    }

    /// The Down arrow opens it too, as it opens every pull-down button of macOS.
    override fileprivate var pressingKeyCodes: Set<UInt16> { [49, 125] }

    public convenience init(title: String, theme: KeelTheme = .default) {
        self.init(title: title, role: .popUpButton, theme: theme)
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: Self.width(of: title) + 30, height: ChartButtonLook.height)
    }

    override public func draw(_ dirtyRect: NSRect) {
        drawGround(fill: isTintedActive ? theme.tint : theme.controlFill)
        let color = ink(isTintedActive ? theme.onTint : theme.text)
        KeelTypography.drawSingleLine(title, in: CGRect(x: 8, y: 0, width: max(0, bounds.width - 28), height: bounds.height), font: Self.font, color: color)
        let chevron = NSBezierPath()
        chevron.move(to: CGPoint(x: bounds.maxX - 16, y: bounds.midY - 2))
        chevron.line(to: CGPoint(x: bounds.maxX - 12, y: bounds.midY + 2))
        chevron.line(to: CGPoint(x: bounds.maxX - 8, y: bounds.midY - 2))
        chevron.lineWidth = 1.6
        chevron.lineCapStyle = .round
        chevron.lineJoinStyle = .round
        color.withAlphaComponent(color.alphaComponent * 0.7).setStroke()
        chevron.stroke()
    }
}

/// `Extended Hours`: a quiet tint of the accent colour while it is on, grey in a window that is not active (`A91`). The chosen
/// interval has the full one.
@MainActor
public final class CompactToolbarToggleButton: ChartBarControl {
    public var isOn: Bool = true {
        didSet {
            setAccessibilityValue(isOn ? 1 : 0)
            if oldValue != isOn { needsDisplay = true }
        }
    }

    public var onToggle: (() -> Void)? {
        get { action }
        set { action = newValue }
    }

    public convenience init(title: String, theme: KeelTheme = .default) {
        self.init(title: title, role: .button, theme: theme)
        setAccessibilityValue(1)
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: Self.width(of: title) + 2 * ChartButtonLook.padding, height: ChartButtonLook.height)
    }

    override public func draw(_ dirtyRect: NSRect) {
        drawGround(fill: isOn ? (theme.isWindowInactive ? theme.tint.withAlphaComponent(theme.tint.alphaComponent * 0.6) : theme.accentSoft) : theme.controlFill)
        KeelTypography.drawSingleLine(
            title, in: bounds.insetBy(dx: 4, dy: 0), font: Self.font,
            color: ink(isOn && !theme.isWindowInactive ? theme.accentInk : theme.text), alignment: .center
        )
    }
}

/// The strip of pinned intervals (`.seg.sm.ch-pins`).
@MainActor
public final class CompactPinnedIntervalsView: KeelFlippedView, KeelThemeable {
    public var chips: [ChartPinnedChipDisplayItem] = [] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onSelectInterval: ((String) -> Void)?

    private var hoveredIndex: Int?
    private var pressedIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private static let font = KeelTypography.systemFont(ofSize: ChartButtonLook.fontSize, weight: .regular, tabularDigits: true)

    private func chipRects() -> [CGRect] {
        var x: CGFloat = 0
        return chips.map { chip in
            let width = max(26, exactWidth(of: chip.shortLabel, font: Self.font) + 2 * ChartButtonLook.padding)
            defer { x += width }
            return CGRect(x: x, y: 0, width: width, height: ChartButtonLook.height)
        }
    }

    private func chipIndex(at event: NSEvent) -> Int? {
        let point = convert(event.locationInWindow, from: nil)
        return chipRects().firstIndex { $0.contains(point) }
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
        NSSize(width: max(26, chipRects().last?.maxX ?? 0), height: ChartButtonLook.height)
    }

    override public var acceptsFirstResponder: Bool { !chips.isEmpty && !isBeingClicked }

    override public func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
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
        needsDisplay = true
    }

    override public func mouseMoved(with event: NSEvent) { setHovered(chipIndex(at: event)) }

    override public func mouseExited(with event: NSEvent) { setHovered(nil) }

    override public func mouseDragged(with event: NSEvent) { setHovered(chipIndex(at: event)) }

    override public func mouseDown(with event: NSEvent) {
        pressedIndex = chipIndex(at: event).flatMap { chips[$0].isAvailable ? $0 : nil }
        setHovered(chipIndex(at: event))
        needsDisplay = true
    }

    override public func mouseUp(with event: NSEvent) {
        guard let pressed = pressedIndex else { return }
        pressedIndex = nil
        needsDisplay = true
        if chipIndex(at: event) == pressed { onSelectInterval?(chips[pressed].id) }
    }

    override public func draw(_ dirtyRect: NSRect) {
        ChartButtonLook.drawGround(bounds, fill: theme.controlFill, theme: theme)
        for (index, (chip, rect)) in zip(chips, chipRects()).enumerated() {
            if chip.isSelected {
                KeelDrawing.fillRoundedRect(rect, radius: ChartButtonLook.radius, color: theme.tint)
            } else if hoveredIndex == index, chip.isAvailable {
                KeelDrawing.fillRoundedRect(rect, radius: ChartButtonLook.radius, color: pressedIndex == index ? theme.pressOverlay : theme.hoverOverlay)
            }
            let color = chip.isSelected ? theme.onTint : (chip.isAvailable ? theme.text : theme.faint)
            KeelTypography.drawSingleLine(chip.shortLabel, in: rect, font: Self.font, color: color, alignment: .center)
        }
        if window?.firstResponder === self {
            KeelDrawing.drawFocusRing(bounds, radius: ChartButtonLook.radius, color: theme.focusRing)
        }
    }
}
