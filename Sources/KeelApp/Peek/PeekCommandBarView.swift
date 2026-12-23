import AppKit
import KeelCore
import KeelUI

/// Renders Regions 5 and 6 of the `520 pt` Peek panel (`panel-cmds.html`, `panel.css` lines 263–274, `PANEL.md` §2 regions 5–6 & R10):
/// - `50 pt` Command Bar: up to 4 capsule action buttons (`height = 30 pt, radius = 15 pt`) with inline key caps (`B`, `S`, `C`, `O`)
///   plus optional right-aligned `More ⌄` capsule (`x = 504`); nothing here ever transmits an order directly to `KeelBroker`.
/// - Optional `28 pt` Footer: one-line consequence or provenance sentence after an info/warning icon.
@MainActor
public final class PeekCommandBarView: KeelFlippedView, KeelThemeable {
    public static let commandBarHeight: CGFloat = CGFloat(PeekPanelMetrics.commandBarHeight)
    public static let footerHeight: CGFloat = CGFloat(PeekPanelMetrics.footHeight)

    public var commandBar: PeekCommandBarViewModel {
        didSet {
            recomputeButtonRects()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var footer: PeekFooterViewModel {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            recomputeButtonRects()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            needsDisplay = true
        }
    }

    public var onSelectCommand: ((PeekCommandButtonViewModel) -> Void)?
    public var onToggleMoreMenu: (() -> Void)?
    public var onBackgroundInteraction: (() -> Void)?

    public private(set) var buttonHitRects: [(button: PeekCommandButtonViewModel, rect: CGRect)] = []
    public private(set) var moreButtonRect: CGRect = .zero

    private enum HitTarget: Equatable {
        case none
        case command(String)
        case more
    }

    private var hoveredTarget: HitTarget = .none
    private var pressedTarget: HitTarget = .none
    private var trackingAreaRef: NSTrackingArea?

    public init(
        commandBar: PeekCommandBarViewModel,
        footer: PeekFooterViewModel,
        localizer: Localizer,
        theme: KeelTheme = .default
    ) {
        self.commandBar = commandBar
        self.footer = footer
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
    }

    override public func accessibilityChildren() -> [Any]? {
        recomputeButtonRects()
        var parts = buttonHitRects.map { button, rect in
            PeekSpokenPart.button(button.title, rect: rect, help: tooltipForTarget(.command(button.id)), isEnabled: button.isEnabled) { [weak self] in
                self?.onSelectCommand?(button)
            }
        }
        if commandBar.hasMoreButton {
            parts.append(.button(localizer.string("peek.cmd.more"), rect: moreButtonRect, help: commandBar.moreTooltip) { [weak self] in
                self?.onToggleMoreMenu?()
            })
        }
        if footer.isVisible {
            let inset = CGFloat(PeekPanelMetrics.contentInsetX)
            parts.append(.text(footer.text, rect: CGRect(
                x: inset, y: Self.commandBarHeight, width: max(0, bounds.width - 2 * inset), height: Self.footerHeight - 4
            )))
        }
        return parts.compactMap { $0.element(in: self) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var preferredHeight: CGFloat {
        Self.commandBarHeight + (footer.isVisible ? Self.footerHeight : 0)
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: CGFloat(PeekPanelMetrics.panelWidth), height: preferredHeight)
    }

    private func recomputeButtonRects() {
        let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
        let rightEdge = max(insetX + 100.0, (bounds.width > 0 ? bounds.width : CGFloat(PeekPanelMetrics.panelWidth)) - insetX)
        let btnY: CGFloat = (Self.commandBarHeight - 30.0) * 0.5
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false)
        let keyFont = KeelTypography.systemFont(ofSize: 11, weight: .medium, tabularDigits: false)

        if commandBar.hasMoreButton {
            let moreTitle = localizer.string("peek.cmd.more")
            let mw = ceil(KeelTypography.measureSingleLine(moreTitle, font: titleFont).width + 13.0 + 11.0 + 5.0 + 12.0)
            moreButtonRect = CGRect(x: rightEdge - mw, y: btnY, width: mw, height: 30.0)
        } else {
            moreButtonRect = .zero
        }

        let maxCommandsX = commandBar.hasMoreButton ? (moreButtonRect.minX - 8.0) : rightEdge
        buttonHitRects.removeAll()
        var cursorX = insetX

        for btn in commandBar.buttons {
            let tw = KeelTypography.measureSingleLine(btn.title, font: titleFont).width
            let keySpace: CGFloat
            if let key = btn.keyCap {
                let kw = max(17.0, ceil(KeelTypography.measureSingleLine(key, font: keyFont).width + 8.0))
                keySpace = 8.0 + kw
            } else {
                keySpace = 0.0
            }
            let rightPad: CGFloat = btn.hasKeyCap ? 9.0 : 13.0
            let bw = ceil(13.0 + tw + keySpace + rightPad)
            guard cursorX + bw <= maxCommandsX + 2.0 else { break }
            let rect = CGRect(x: cursorX, y: btnY, width: bw, height: 30.0)
            buttonHitRects.append((btn, rect))
            cursorX += bw + 8.0
        }
    }

    override public func layout() {
        super.layout()
        recomputeButtonRects()
        placeKeyStops()
    }

    // MARK: Keyboard

    /// Where Tab stops: one view over each drawn button, which takes keys and leaves the pointer to the bar. A button that stays
    /// keeps its view, and with it the keyboard, while prices move.
    private var keyStops: [String: PeekCommandKeyStop] = [:]
    private static let moreKeyStop = "\u{0}more"

    private func placeKeyStops() {
        var wanted: [(id: String, title: String, rect: CGRect, press: @MainActor () -> Void)] = buttonHitRects
            .filter(\.button.isEnabled)
            .map { button, rect in (button.id, button.title, rect, { [weak self] in self?.pressCommand(button.id) }) }
        if commandBar.hasMoreButton {
            wanted.append((Self.moreKeyStop, localizer.string("peek.cmd.more"), moreButtonRect, { [weak self] in self?.onToggleMoreMenu?() }))
        }
        for (id, stop) in keyStops where !wanted.contains(where: { $0.id == id }) {
            stop.removeFromSuperview()
            keyStops[id] = nil
        }
        for item in wanted {
            let stop = keyStops[item.id] ?? PeekCommandKeyStop()
            keyStops[item.id] = stop
            stop.setAccessibilityLabel(item.title)
            stop.onPress = item.press
            stop.ringColor = theme.focusRing
            if stop.frame != item.rect { stop.frame = item.rect }
            if stop.superview == nil { addSubview(stop) }
        }
    }

    /// The button as it is now: what it does may have changed since its view was placed.
    private func pressCommand(_ id: String) {
        guard let button = commandBar.buttons.first(where: { $0.id == id }), button.isEnabled else { return }
        onSelectCommand?(button)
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

    private func targetAt(_ point: CGPoint) -> HitTarget {
        if commandBar.hasMoreButton && moreButtonRect.contains(point) {
            return .more
        }
        for (btn, rect) in buttonHitRects where rect.contains(point) {
            return .command(btn.id)
        }
        return .none
    }

    private func tooltipForTarget(_ target: HitTarget) -> String? {
        switch target {
        case .none:
            return nil
        case .more:
            // `panel.css` line 32: More's tooltip stays hidden while its menu is open.
            return commandBar.isMoreMenuOpen ? nil : commandBar.moreTooltip
        case .command(let id):
            guard let btn = buttonHitRects.first(where: { $0.button.id == id })?.button else {
                return nil
            }
            if let key = btn.keyCap, btn.isEnabled {
                return "\(btn.tooltip) (\(key))"
            }
            return btn.tooltip
        }
    }

    override public func mouseMoved(with event: NSEvent) {
        recomputeButtonRects()
        let pt = convert(event.locationInWindow, from: nil)
        let hit = targetAt(pt)
        if hit != hoveredTarget {
            hoveredTarget = hit
            toolTip = tooltipForTarget(hit)
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if hoveredTarget != .none {
            hoveredTarget = .none
            toolTip = nil
            needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        recomputeButtonRects()
        let pt = convert(event.locationInWindow, from: nil)
        let hit = targetAt(pt)
        if hit != .more {
            onBackgroundInteraction?()
        }
        pressedTarget = hit
        needsDisplay = true
    }

    override public func mouseUp(with event: NSEvent) {
        let wasPressed = pressedTarget
        pressedTarget = .none
        recomputeButtonRects()
        let pt = convert(event.locationInWindow, from: nil)
        let nowHit = targetAt(pt)
        needsDisplay = true

        guard wasPressed == nowHit else { return }
        switch nowHit {
        case .more:
            onToggleMoreMenu?()
        case .command(let id):
            if let btn = buttonHitRects.first(where: { $0.button.id == id })?.button {
                onSelectCommand?(btn)
            }
        case .none:
            break
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        recomputeButtonRects()

        // Top hairline (`box-shadow: inset 0 1px 0 var(--sep)`)
        let topRule = NSBezierPath()
        topRule.lineWidth = 1.0
        topRule.move(to: CGPoint(x: 0, y: 0.5))
        topRule.line(to: CGPoint(x: bounds.width, y: 0.5))
        theme.separator.setStroke()
        topRule.stroke()

        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false)
        let keyFont = KeelTypography.systemFont(ofSize: 11, weight: .medium, tabularDigits: false)

        // 1. Primary command capsules
        for (btn, rect) in buttonHitRects {
            let alpha: CGFloat = btn.isEnabled ? 1.0 : 0.45
            KeelDrawing.fillRoundedRect(rect, radius: 15.0, color: theme.controlFill.faded(by: alpha))
            if btn.isEnabled {
                if pressedTarget == .command(btn.id) {
                    KeelDrawing.fillRoundedRect(rect, radius: 15.0, color: theme.pressOverlay)
                } else if hoveredTarget == .command(btn.id) {
                    KeelDrawing.fillRoundedRect(rect, radius: 15.0, color: theme.hoverOverlay)
                }
            }
            if let edge = theme.controlEdge {
                KeelDrawing.strokeRoundedRect(rect, radius: 15.0, lineWidth: 1.0, color: edge.faded(by: alpha))
            }

            let tw = KeelTypography.measureSingleLine(btn.title, font: titleFont).width + 1.0
            KeelTypography.drawSingleLine(
                btn.title,
                in: CGRect(x: rect.minX + 13.0, y: rect.minY, width: tw, height: rect.height),
                font: titleFont,
                color: theme.text.withAlphaComponent(alpha)
            )

            if let key = btn.keyCap {
                let kw = max(17.0, ceil(KeelTypography.measureSingleLine(key, font: keyFont).width + 8.0))
                let keyRect = CGRect(
                    x: rect.maxX - 9.0 - kw,
                    y: rect.midY - 8.5,
                    width: kw,
                    height: 17.0
                )
                KeelDrawing.fillRoundedRect(keyRect, radius: 5.0, color: theme.controlSubtleFill)
                KeelDrawing.strokeRoundedRect(keyRect, radius: 5.0, lineWidth: 1, color: theme.controlTrack)
                KeelTypography.drawSingleLine(
                    key,
                    in: keyRect,
                    font: keyFont,
                    color: theme.text.withAlphaComponent(alpha),
                    alignment: .center
                )
            }
        }

        // 2. Right-aligned `More ⌄` capsule
        if commandBar.hasMoreButton {
            let fill = commandBar.isMoreMenuOpen ? theme.selectionSoft : theme.controlFill
            KeelDrawing.fillRoundedRect(moreButtonRect, radius: 15.0, color: fill)
            if pressedTarget == .more {
                KeelDrawing.fillRoundedRect(moreButtonRect, radius: 15.0, color: theme.pressOverlay)
            } else if hoveredTarget == .more && !commandBar.isMoreMenuOpen {
                KeelDrawing.fillRoundedRect(moreButtonRect, radius: 15.0, color: theme.hoverOverlay)
            }
            if let edge = theme.controlEdge { KeelDrawing.strokeRoundedRect(moreButtonRect, radius: 15.0, lineWidth: 1.0, color: edge) }

            let moreTitle = localizer.string("peek.cmd.more")
            let tw = KeelTypography.measureSingleLine(moreTitle, font: titleFont).width + 1.0
            KeelTypography.drawSingleLine(
                moreTitle,
                in: CGRect(x: moreButtonRect.minX + 13.0, y: moreButtonRect.minY, width: tw, height: moreButtonRect.height),
                font: titleFont,
                color: theme.text
            )
            let chevRect = CGRect(
                x: moreButtonRect.maxX - 11.0 - 12.0,
                y: moreButtonRect.midY - 6.0,
                width: 12.0,
                height: 12.0
            )
            KeelDrawing.drawChevron(direction: .down, in: chevRect, lineWidth: 1.35, color: theme.muted)
        }

        // 3. Footer (`28 pt` high when `footer.isVisible`)
        if footer.isVisible {
            let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
            let rightEdge = max(insetX + 80.0, bounds.width - insetX)
            let footTop = Self.commandBarHeight
            let iconBox = CGRect(x: insetX, y: footTop + (Self.footerHeight - 4.0 - 13.0) * 0.5, width: 13.0, height: 13.0)
            let iconColor = (footer.iconName == "warning") ? theme.warning : theme.muted
            PeekThemePalette.drawIcon(named: footer.iconName, in: iconBox, pointSize: 11.5, color: iconColor)

            let footFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
            let textX = iconBox.maxX + 7.0
            if rightEdge > textX + 8.0 {
                KeelTypography.drawSingleLine(
                    footer.text,
                    in: CGRect(x: textX, y: footTop, width: rightEdge - textX, height: Self.footerHeight - 4.0),
                    font: footFont,
                    color: theme.muted
                )
            }
        }
    }
}

/// The keyboard on one button of the command bar. The bar draws the button and answers the pointer; VoiceOver finds the button in
/// the bar.
@MainActor
final class PeekCommandKeyStop: KeelFlippedView {
    var onPress: (@MainActor () -> Void)?
    var ringColor: NSColor = .keyboardFocusIndicatorColor

    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func keyDown(with event: NSEvent) {
        guard [49, 36, 76].contains(event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
            super.keyDown(with: event)
            return
        }
        // A key that is held presses once.
        if !event.isARepeat { onPress?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        if window?.firstResponder === self { KeelDrawing.drawFocusRing(bounds, radius: 15, color: ringColor) }
    }
}
