import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Renders Regions 5 and 6 of the `520 pt` Peek panel (`panel-cmds.html`, `panel.css` lines 263–274, `PANEL.md` §2 regions 5–6 & R10):
/// - `50 pt` Command Bar: up to 4 capsule action buttons (`height = 30 pt, radius = 15 pt`) with inline key caps (`B`, `S`, `C`, `O`)
///   plus optional round More button with three dots (`x = 504`); nothing here ever transmits an order directly to `KeelBroker`.
/// - Optional `28 pt` Footer: one-line consequence or provenance sentence after an info/warning icon.
@MainActor
public final class PeekCommandBarView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    public static let commandBarHeight: CGFloat = CGFloat(PeekPanelMetrics.commandBarHeight)
    public static let footerHeight: CGFloat = CGFloat(PeekPanelMetrics.footHeight)

    private var _commandBar: PeekCommandBarViewModel
    public var commandBar: PeekCommandBarViewModel {
        get { _commandBar }
        set {
            let oldValue = _commandBar
            guard newValue != oldValue else { return }
            if !Self.visualBarDiffers(oldValue, newValue) {
                _commandBar = newValue
                return
            }
            _commandBar = newValue
            let structureChanged = Self.barStructureChanged(oldValue, newValue)
            recomputeButtonRects()
            reconcileAfterBarUpdate(targetChanged: false, structureChanged: structureChanged)
            syncGlassBodies()
            needsLayout = true
            needsDisplay = true
        }
    }

    public private(set) var target: PeekResolvedTarget?

    public var clock: any KeelClock {
        get { pointerGuard.clock }
        set { pointerGuard.clock = newValue }
    }

    /// True while inside the 0.6-second post-change pointer guard (`A172`).
    internal var isControlPressGuarded: Bool { pointerGuard.isGuarded }
    /// Until then no pointer presses `Cancel Order…`: what lay over it has just closed (`A171`).
    var cancelHeldUntil: Date?

    public var footer: PeekFooterViewModel {
        didSet {
            guard footer != oldValue else { return }
            if footer.isVisible != oldValue.isVisible {
                invalidateIntrinsicContentSize()
                needsLayout = true
            }
            needsDisplay = true
        }
    }

    private var _localizer: Localizer
    public var localizer: Localizer {
        get { _localizer }
        set {
            guard newValue != _localizer else { return }
            _localizer = newValue
            recomputeButtonRects()
            syncGlassBodies()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            if theme.isWindowInactive && !oldValue.isWindowInactive {
                cancelPointerState(clearHover: true)
            }
            syncGlassBodies(forceRedraw: true)
            needsDisplay = true
        }
    }

    public var onSelectCommand: ((PeekCommandButtonViewModel) -> Void)?
    public var onToggleMoreMenu: (() -> Void)?
    public var onBackgroundInteraction: (() -> Void)?

    public private(set) var buttonHitRects: [(button: PeekCommandButtonViewModel, rect: CGRect)] = []
    public private(set) var moreButtonRect: CGRect = .zero

    /// Kept by command id so refreshes update in place and never flicker the glass.
    private(set) var commandBodies: [String: KeelGlassBody] = [:]
    private var lastSyncedButtons: [String: PeekCommandButtonViewModel] = [:]
    private var lastSyncedMoreOpen: Bool?
    private var lastSyncedLayoutWidth: CGFloat = -1
    private var lastLayoutWindowFrame: CGRect?
    private var pendingLayoutReconcile = false
    private var pendingUserBarTargetPredicate: ((PeekResolvedTarget) -> Bool)?
    let moreBody: KeelGlassBody
    private let focusOverlay = PeekCommandFocusOverlay()

    private enum GuardThing: Equatable {
        case resolved(PeekResolvedTarget)
        case standalone
    }

    private enum HitTarget: Equatable {
        case none
        case command(String)
        case more
    }

    private enum PressAction: Equatable {
        case command(PeekCommandAction)
        case more
    }

    private typealias PointerGuard = KeelPointerGuard<GuardThing, HitTarget, KeelPointerNoPlace, PressAction>

    private let pointerGuard: PointerGuard
    private var hoveredTarget: HitTarget = .none
    private var trackingAreaRef: NSTrackingArea?

    public init(
        commandBar: PeekCommandBarViewModel,
        footer: PeekFooterViewModel,
        localizer: Localizer,
        theme: KeelTheme = .default,
        clock: any KeelClock = SystemClock(),
        target: PeekResolvedTarget? = nil
    ) {
        self._commandBar = commandBar
        self.footer = footer
        self._localizer = localizer
        self.theme = theme
        self.target = target
        self.pointerGuard = PointerGuard(clock: clock)
        self.moreBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        clipsToBounds = false
        moreBody.onDraw = { [weak self] rect in self?.drawMoreButton(in: rect) }
        focusOverlay.onDraw = { [weak self] _ in self?.drawFocusRings() }
        addSubview(moreBody)
        addSubview(focusOverlay)
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerState(clearHover: clearHover) }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(applicationDidResignActive(_:)),
            name: NSApplication.didResignActiveNotification,
            object: NSApp
        )
    }

    /// Atomically updates target, command bar, footer, and localizer from `PeekContainerController`.
    /// Quotes that change neither target nor drawn controls return early without touching layout, glass, or pointer state.
    public func update(
        target newTarget: PeekResolvedTarget,
        commandBar newBar: PeekCommandBarViewModel,
        footer newFooter: PeekFooterViewModel,
        localizer newLocalizer: Localizer
    ) {
        let oldTarget = self.target
        let oldBar = _commandBar
        let targetChanged = oldTarget != newTarget
        let languageChanged = _localizer != newLocalizer
        let visualBarChanged = Self.visualBarDiffers(oldBar, newBar)

        if !targetChanged && !languageChanged && !visualBarChanged {
            _commandBar = newBar
            if footer != newFooter { footer = newFooter }
            return
        }

        self.target = newTarget
        _commandBar = newBar
        if languageChanged {
            _localizer = newLocalizer
        }
        if footer != newFooter {
            footer = newFooter
        }

        let structureChanged = targetChanged || Self.barStructureChanged(oldBar, newBar)
        recomputeButtonRects()
        reconcileAfterBarUpdate(targetChanged: targetChanged, structureChanged: structureChanged)
        syncGlassBodies()
        needsLayout = true
        needsDisplay = true
    }

    /// Records that a click on this button bar itself is expected to switch the preview to a matching target,
    /// so that target transition needs no waiting even if `PeekPanelContinuity` delays it briefly (`A172`).
    public func noteOwnBarTargetChange(matching predicate: @escaping (PeekResolvedTarget) -> Bool) {
        pendingUserBarTargetPredicate = predicate
    }

    private static func visualBarDiffers(_ lhs: PeekCommandBarViewModel, _ rhs: PeekCommandBarViewModel) -> Bool {
        lhs.buttons != rhs.buttons
            || lhs.hasMoreButton != rhs.hasMoreButton
            || lhs.isMoreMenuOpen != rhs.isMoreMenuOpen
            || lhs.moreTooltip != rhs.moreTooltip
    }

    private static func barStructureChanged(_ lhs: PeekCommandBarViewModel, _ rhs: PeekCommandBarViewModel) -> Bool {
        guard lhs.hasMoreButton == rhs.hasMoreButton,
              lhs.buttons.count == rhs.buttons.count else {
            return true
        }
        for (a, b) in zip(lhs.buttons, rhs.buttons) {
            if a.id != b.id || a.isEnabled != b.isEnabled {
                return true
            }
        }
        return false
    }

    private var currentGuardThing: GuardThing {
        target.map(GuardThing.resolved) ?? .standalone
    }

    /// A floating non-key panel accepts a single click only while Keel is active and the main window has the keyboard (`A172`).
    private var isFloatingPanelReadyForClick: Bool {
        guard let window, !window.canBecomeKey else { return true }
        return NSApp.isActive && window.parent?.isKeyWindow == true && !theme.isWindowInactive
    }

    override public func viewDidUnhide() {
        super.viewDidUnhide()
        pointerGuard.noteSurfaceRevealed()
        pendingLayoutReconcile = true
        needsLayout = true
    }

    @objc private func applicationDidResignActive(_ notification: Notification) {
        cancelPointerState(clearHover: true)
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

    override public func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        if let window, !window.canBecomeKey {
            return isFloatingPanelReadyForClick
        }
        return super.acceptsFirstMouse(for: event)
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? PeekCommandBarView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    public func keelAccessibilityChild(at point: NSPoint) -> Any? {
        guard let kids = accessibilityChildren() else { return nil }
        for child in kids.reversed() {
            if let el = child as? NSAccessibilityElement, el.accessibilityFrame().contains(point) { return el }
        }
        return nil
    }

    private func cancelPointerState(clearHover: Bool) {
        let had = pointerGuard.hasActivePress || pointerGuard.isSwallowingPress || hoveredTarget != .none
        pendingUserBarTargetPredicate = nil
        pointerGuard.noteSurfaceLostPointer()
        if clearHover || hoveredTarget != .none {
            hoveredTarget = .none
            toolTip = nil
        }
        if had {
            refreshBodiesDisplay()
            needsDisplay = true
        }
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
        let btnH: CGFloat = 32.0
        let btnY: CGFloat = (Self.commandBarHeight - btnH) * 0.5
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false)
        let keyFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)

        if commandBar.hasMoreButton {
            moreButtonRect = CGRect(x: rightEdge - btnH, y: btnY, width: btnH, height: btnH)
        } else {
            moreButtonRect = .zero
        }

        let maxCommandsX = commandBar.hasMoreButton ? (moreButtonRect.minX - 8.0) : rightEdge
        let widths = commandBar.buttons.map { btn -> CGFloat in
            let tw = KeelTypography.measureSingleLine(btn.title, font: titleFont).width
            let keySpace: CGFloat
            if let key = btn.keyCap {
                let kw = max(18.0, ceil(KeelTypography.measureSingleLine(key, font: keyFont).width + 8.0))
                keySpace = 8.0 + kw
            } else {
                keySpace = 0.0
            }
            let rightPad: CGFloat = btn.hasKeyCap ? 9.0 : 13.0
            return ceil(13.0 + tw + keySpace + rightPad)
        }
        // A row that is a little too long moves together before one of its commands goes.
        let room = maxCommandsX + 2.0 - insetX - widths.reduce(0, +)
        let gap = min(8.0, max(4.0, floor(room / CGFloat(max(1, widths.count - 1)))))
        buttonHitRects.removeAll()
        var cursorX = insetX

        for (btn, bw) in zip(commandBar.buttons, widths) {
            guard cursorX + bw <= maxCommandsX + 2.0 else { break }
            let rect = CGRect(x: cursorX, y: btnY, width: bw, height: btnH)
            buttonHitRects.append((btn, rect))
            cursorX += bw + gap
        }
    }

    override public func layout() {
        super.layout()
        let resized = bounds.width != lastSyncedLayoutWidth
        lastSyncedLayoutWidth = bounds.width
        recomputeButtonRects()
        let windowFrame = window != nil ? convert(bounds, to: nil) : frame
        let movedInWindow = lastLayoutWindowFrame != nil && lastLayoutWindowFrame != windowFrame
        lastLayoutWindowFrame = windowFrame
        if pointerGuard.hasActivePress {
            validateActivePress()
        }
        if pendingLayoutReconcile || pointerGuard.needsPostChangeCheck || (movedInWindow && pointerGuard.isTrackingPointer) {
            let armOnNil = pendingLayoutReconcile || pointerGuard.needsPostChangeCheck
            pendingLayoutReconcile = false
            let outcome = pointerGuard.reconcileAfterContentChange(
                containerFrameChanged: movedInWindow && !armOnNil,
                armWhenSpotWasNil: armOnNil,
                fromLayout: true,
                isLayoutPending: isHiddenOrHasHiddenAncestor || bounds.width <= 0
            ) { [weak self] fallback in
                self?.currentSpot(fallbackToWindowPointer: fallback)
            }
            if outcome == .armedGuard || outcome == .clearHover {
                hoveredTarget = .none
                toolTip = nil
            }
        }
        syncGlassBodies(forceRedraw: resized)
        placeKeyStops()
        let focusFrame = bounds.insetBy(dx: -KeelMetrics.focusRingPad, dy: -KeelMetrics.focusRingPad)
        if focusOverlay.frame != focusFrame { focusOverlay.frame = focusFrame }
    }

    private func syncGlassBodies(forceRedraw: Bool = false) {
        let wantedIds = Set(buttonHitRects.map(\.button.id))
        var bodiesChanged = forceRedraw
        for (id, body) in commandBodies where !wantedIds.contains(id) {
            body.removeFromSuperview()
            commandBodies[id] = nil
            lastSyncedButtons[id] = nil
            bodiesChanged = true
        }
        for (btn, rect) in buttonHitRects {
            let body: KeelGlassBody
            var isNew = false
            if let existing = commandBodies[btn.id] {
                body = existing
            } else {
                let created = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                let buttonId = btn.id
                created.onDraw = { [weak self] localRect in self?.drawCommandButton(id: buttonId, in: localRect) }
                addSubview(created, positioned: .below, relativeTo: focusOverlay)
                commandBodies[btn.id] = created
                body = created
                isNew = true
            }
            let tone = Self.commandTone(btn)
            body.theme = theme
            body.isUsable = btn.isEnabled
            body.isFlat = (tone == .buy || tone == .sell) && theme.isWindowInactive
            switch tone {
            case .buy:
                body.tint = (btn.isEnabled && !theme.isWindowInactive) ? theme.riseFill : nil
                body.plainFill = !btn.isEnabled ? theme.disabledGlassFill : (theme.isWindowInactive ? theme.selectedRowUnfocused : theme.riseFill)
                body.tintsPlainFill = false
            case .sell:
                body.tint = (btn.isEnabled && !theme.isWindowInactive) ? theme.fallFill : nil
                body.plainFill = !btn.isEnabled ? theme.disabledGlassFill : (theme.isWindowInactive ? theme.selectedRowUnfocused : theme.fallFill)
                body.tintsPlainFill = false
            case .destructive:
                body.tint = (btn.isEnabled && !theme.isWindowInactive) ? theme.glassDanger : nil
                body.plainFill = btn.isEnabled ? nil : theme.disabledGlassFill
                body.tintsPlainFill = true
            case .standard:
                body.tint = nil
                body.plainFill = btn.isEnabled ? nil : theme.disabledGlassFill
                body.tintsPlainFill = true
            }
            let frameChanged = body.frame != rect
            if frameChanged { body.frame = rect }
            if isNew || forceRedraw || frameChanged || lastSyncedButtons[btn.id] != btn {
                lastSyncedButtons[btn.id] = btn
                body.needsDisplay = true
                bodiesChanged = true
            }
        }

        let moreHidden = !commandBar.hasMoreButton || moreButtonRect.isEmpty
        if moreBody.isHidden != moreHidden {
            moreBody.isHidden = moreHidden
            bodiesChanged = true
        }
        moreBody.theme = theme
        if !moreHidden {
            let frameChanged = moreBody.frame != moreButtonRect
            if frameChanged { moreBody.frame = moreButtonRect }
            if forceRedraw || frameChanged || lastSyncedMoreOpen != commandBar.isMoreMenuOpen {
                lastSyncedMoreOpen = commandBar.isMoreMenuOpen
                moreBody.needsDisplay = true
                bodiesChanged = true
            }
        } else {
            lastSyncedMoreOpen = nil
        }
        if bodiesChanged { focusOverlay.needsDisplay = true }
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
            stop.onFocusChanged = { [weak self] in self?.focusOverlay.needsDisplay = true }
            if stop.frame != item.rect { stop.frame = item.rect }
            if stop.superview == nil { addSubview(stop, positioned: .below, relativeTo: focusOverlay) }
        }
        focusOverlay.needsDisplay = true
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

    private func enabledControlAt(_ point: CGPoint) -> HitTarget? {
        if commandBar.hasMoreButton && moreButtonRect.contains(point) {
            return .more
        }
        for (btn, rect) in buttonHitRects where rect.contains(point) {
            return btn.isEnabled ? .command(btn.id) : nil
        }
        return nil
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
        return PointerGuard.Spot(
            windowPoint: winPt,
            isInside: true,
            thing: currentGuardThing,
            control: enabledControlAt(localPt),
            place: .init()
        )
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
        let changed = pointerGuard.validatePress { press in
            guard press.thing == currentGuardThing, !isHiddenOrHasHiddenAncestor else { return false }
            let localPt = convert(press.pressPointInWindow, from: nil)
            switch (press.control, press.action) {
            case (.more, .more):
                return commandBar.hasMoreButton && moreButtonRect.contains(localPt)
            case (.command(let id), .command(let expectedAction)):
                guard let entry = buttonHitRects.first(where: { $0.button.id == id }) else { return false }
                return entry.button.isEnabled
                    && entry.button.action == expectedAction
                    && entry.rect.contains(localPt)
            default:
                return false
            }
        }
        if changed {
            refreshBodiesDisplay()
            needsDisplay = true
        }
    }

    private func reconcileAfterBarUpdate(targetChanged: Bool, structureChanged: Bool) {
        if pointerGuard.hasActivePress {
            validateActivePress()
        }
        if targetChanged, let matcher = pendingUserBarTargetPredicate {
            pendingUserBarTargetPredicate = nil
            if let target, matcher(target) {
                pendingLayoutReconcile = false
                let nextSpot = currentSpot(fallbackToWindowPointer: false)
                pointerGuard.noteUserChangedSurface(to: nextSpot)
                if let nextSpot, nextSpot.isInside {
                    let pt = convert(nextSpot.windowPoint, from: nil)
                    hoveredTarget = targetAt(pt)
                    toolTip = tooltipForTarget(hoveredTarget)
                } else {
                    hoveredTarget = .none
                    toolTip = nil
                }
                return
            }
        }
        if targetChanged || structureChanged {
            pendingLayoutReconcile = true
        }
        let armOnNil = targetChanged || structureChanged
        let outcome = pointerGuard.reconcileAfterContentChange(
            armWhenSpotWasNil: armOnNil,
            fromLayout: false,
            isLayoutPending: isHiddenOrHasHiddenAncestor || bounds.width <= 0 || needsLayout
        ) { [weak self] fallback in
            self?.currentSpot(fallbackToWindowPointer: fallback)
        }
        if outcome == .armedGuard || outcome == .clearHover {
            hoveredTarget = .none
            toolTip = nil
        } else if hoveredTarget != .none {
            let nextTip = tooltipForTarget(hoveredTarget)
            if toolTip != nextTip { toolTip = nextTip }
        }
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
        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)
        let nextSpot = spot(atWindowPoint: winPt)
        guard pointerGuard.notePointerMoved(to: nextSpot) else { return }
        let hit = nextSpot.isInside ? targetAt(pt) : .none
        if hit != hoveredTarget {
            hoveredTarget = hit
            toolTip = tooltipForTarget(hit)
            refreshBodiesDisplay()
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if pointerGuard.hasActivePress {
            let changed = pointerGuard.dragPress(isOverPressedControl: false)
            let hadHover = hoveredTarget != .none
            hoveredTarget = .none
            toolTip = nil
            if changed || hadHover {
                refreshBodiesDisplay()
                needsDisplay = true
            }
            return
        }
        pointerGuard.notePointerExited()
        if hoveredTarget != .none {
            hoveredTarget = .none
            toolTip = nil
            refreshBodiesDisplay()
            needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control) else { return }
        guard isFloatingPanelReadyForClick else { return }
        recomputeButtonRects()
        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)
        let current = spot(atWindowPoint: winPt)
        let prepOutcome = pointerGuard.prepareForPress(at: current)
        if prepOutcome == .armedGuard {
            hoveredTarget = .none
            toolTip = nil
        }

        let hit = current.isInside ? targetAt(pt) : .none
        switch hit {
        case .none:
            pointerGuard.cancelPress()
            onBackgroundInteraction?()
        case .more:
            guard commandBar.hasMoreButton else {
                pointerGuard.swallowPress()
                return
            }
            if pointerGuard.isGuarded(at: current) {
                pointerGuard.swallowPress()
                return
            }
            if pointerGuard.beginPress(at: current, action: .more) {
                hoveredTarget = .more
                refreshBodiesDisplay()
                needsDisplay = true
            }
        case .command(let id):
            guard let btn = buttonHitRects.first(where: { $0.button.id == id })?.button, btn.isEnabled else {
                pointerGuard.swallowPress()
                return
            }
            // The second press of a double click never cancels: the first one was for something else (`A171`).
            var isCancelHeld = false
            if case .cancelOrder = btn.action {
                isCancelHeld = event.clickCount > 1 || cancelHeldUntil.map { clock.now < $0 } == true
            }
            if isCancelHeld || pointerGuard.isGuarded(at: current) {
                pointerGuard.swallowPress()
                return
            }
            onBackgroundInteraction?()
            if pointerGuard.beginPress(at: current, action: .command(btn.action)) {
                hoveredTarget = hit
                refreshBodiesDisplay()
                needsDisplay = true
            }
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        if pointerGuard.isSwallowingPress { return }
        guard pointerGuard.hasActivePress else { return }
        recomputeButtonRects()
        validateActivePress()
        guard let press = pointerGuard.activePress, !press.isInvalidated else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let hit = targetAt(pt)
        let isStillOver: Bool
        switch (hit, press.control, press.action) {
        case (.more, .more, .more):
            isStillOver = commandBar.hasMoreButton
        case (.command(let id), .command(let pressedId), .command(let expectedAction)) where id == pressedId:
            isStillOver = buttonHitRects.first(where: { $0.button.id == id })?.button.action == expectedAction
                && buttonHitRects.first(where: { $0.button.id == id })?.button.isEnabled == true
        default:
            isStillOver = false
        }
        let pressChanged = pointerGuard.dragPress(isOverPressedControl: isStillOver)
        let nextHover: HitTarget = isStillOver ? hit : .none
        if pressChanged || nextHover != hoveredTarget {
            hoveredTarget = nextHover
            refreshBodiesDisplay()
            needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        if pointerGuard.isSwallowingPress {
            _ = pointerGuard.endPress(isExposed: false) { _ in false }
            return
        }
        recomputeButtonRects()
        validateActivePress()
        let winPt = event.locationInWindow
        let pt = convert(winPt, from: nil)
        let isExposed = KeelPointer.isExposedAt(winPt, in: self)
        let nowHit = isExposed && visibleRect.intersection(bounds).contains(pt) ? targetAt(pt) : .none
        let releaseSpot = spot(atWindowPoint: winPt)

        let resolvedAction = pointerGuard.endPress(at: releaseSpot, isExposed: isExposed) { press in
            guard press.thing == currentGuardThing, press.control == nowHit else { return false }
            switch (nowHit, press.action) {
            case (.more, .more):
                return commandBar.hasMoreButton
            case (.command(let id), .command(let expectedAction)):
                guard let btn = buttonHitRects.first(where: { $0.button.id == id })?.button else { return false }
                return btn.isEnabled && btn.action == expectedAction
            default:
                return false
            }
        }

        if visibleRect.intersection(bounds).contains(pt), isExposed {
            hoveredTarget = pointerGuard.isHoverSuppressed ? .none : nowHit
            toolTip = hoveredTarget == .none ? nil : tooltipForTarget(hoveredTarget)
            _ = pointerGuard.notePointerMoved(to: releaseSpot)
        } else {
            hoveredTarget = .none
            toolTip = nil
            pointerGuard.notePointerExited()
        }
        refreshBodiesDisplay()
        needsDisplay = true

        guard let resolvedAction else { return }
        switch resolvedAction {
        case .more:
            onToggleMoreMenu?()
        case .command(let action):
            if let btn = buttonHitRects.first(where: { $0.button.action == action && $0.button.isEnabled })?.button {
                onSelectCommand?(btn)
            }
        }
    }

    private func refreshBodiesDisplay() {
        for body in commandBodies.values { body.needsDisplay = true }
        moreBody.needsDisplay = true
    }

    private enum CommandTone {
        case standard
        case destructive
        case buy
        case sell
    }

    private static func commandTone(_ btn: PeekCommandButtonViewModel) -> CommandTone {
        switch btn.action {
        case .cancelOrder, .deleteNotification, .deleteAlert:
            return .destructive
        case .buySymbol:
            return .buy
        case .sellSymbol:
            return .sell
        case .buyOrSellFillAgain(_, let side, _, _):
            return side == .buy ? .buy : .sell
        default:
            return .standard
        }
    }

    private func drawCommandButton(id: String, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0,
              let btn = buttonHitRects.first(where: { $0.button.id == id })?.button else { return }
        let tone = Self.commandTone(btn)
        let isFullTint = (tone == .buy || tone == .sell) && btn.isEnabled && !theme.isWindowInactive
        let alpha: CGFloat = btn.isEnabled ? 1.0 : KeelTheme.disabledStrength
        if btn.isEnabled, !theme.isWindowInactive {
            let isPressed = pointerGuard.visuallyPressedControl?.control == .command(btn.id)
            let isHovered = hoveredTarget == .command(btn.id)
            if isPressed || isHovered {
                let plain = commandBodies[btn.id]?.isPlain == true
                let glow = isFullTint
                    ? theme.tintedGlassPointerOverlay(isPressed: isPressed)
                    : theme.glassPointerOverlay(isPressed: isPressed, isPlain: plain)
                KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: glow)
            }
        }

        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false)
        let keyFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
        let ink: NSColor
        if !btn.isEnabled {
            ink = theme.disabledInk
        } else if isFullTint {
            ink = theme.onAccent
        } else if tone == .destructive && !theme.isWindowInactive {
            ink = theme.destructiveInk
        } else {
            ink = theme.glassInk
        }

        let tw = KeelTypography.measureSingleLine(btn.title, font: titleFont).width + 1.0
        KeelTypography.drawSingleLine(
            btn.title,
            in: CGRect(x: rect.minX + 13.0, y: rect.minY, width: tw, height: rect.height),
            font: titleFont,
            color: ink
        )

        if let key = btn.keyCap {
            let kw = max(18.0, ceil(KeelTypography.measureSingleLine(key, font: keyFont).width + 8.0))
            let keyRect = CGRect(
                x: rect.maxX - 9.0 - kw,
                y: rect.midY - 9.0,
                width: kw,
                height: 18.0
            )
            let keyFill = isFullTint ? theme.tintedKeyCapFill : theme.controlSubtleFill
            let keyBorder = isFullTint
                ? ink.withAlphaComponent(0.28)
                : theme.text.withAlphaComponent(0.24 * alpha)
            KeelDrawing.fillRoundedRect(keyRect, radius: 5.0, color: keyFill)
            KeelDrawing.strokeRoundedRect(keyRect, radius: 5.0, lineWidth: 0.5, color: keyBorder)
            KeelTypography.drawSingleLine(
                key,
                in: keyRect,
                font: keyFont,
                color: ink,
                alignment: .center
            )
        }
    }

    private func drawMoreButton(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        if commandBar.isMoreMenuOpen {
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.glassSelectedPill)
        } else if !theme.isWindowInactive {
            let isPressed = pointerGuard.visuallyPressedControl?.control == .more
            let isHovered = hoveredTarget == .more
            if isPressed || isHovered {
                let glow = theme.glassPointerOverlay(isPressed: isPressed, isPlain: moreBody.isPlain)
                KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: glow)
            }
        }
        KeelDrawing.drawSymbol(named: "ellipsis", in: rect, pointSize: 13, color: theme.glassInk)
    }

    private func drawFocusRings() {
        // The panel that floats never has the keyboard, so none of its buttons shows a ring.
        guard let window, window.canBecomeKey else { return }
        for stop in keyStops.values where window.firstResponder === stop {
            let shifted = stop.frame.offsetBy(dx: KeelMetrics.focusRingPad, dy: KeelMetrics.focusRingPad)
            KeelDrawing.drawFocusRing(shifted, radius: 16, color: theme.focusRing)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Top hairline (`box-shadow: inset 0 1px 0 var(--sep)`)
        let topRule = NSBezierPath()
        topRule.lineWidth = 1.0
        topRule.move(to: CGPoint(x: 0, y: 0.5))
        topRule.line(to: CGPoint(x: bounds.width, y: 0.5))
        theme.separator.setStroke()
        topRule.stroke()

        // Footer (`28 pt` high when `footer.isVisible`)
        if footer.isVisible {
            let insetX = CGFloat(PeekPanelMetrics.contentInsetX)
            let rightEdge = max(insetX + 80.0, bounds.width - insetX)
            let footTop = Self.commandBarHeight
            let iconBox = CGRect(x: insetX, y: footTop + (Self.footerHeight - 4.0 - 13.0) * 0.5, width: 13.0, height: 13.0)
            PeekThemePalette.drawIcon(named: footer.iconName, in: iconBox, pointSize: 11.5, color: theme.muted)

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

/// Draws keyboard focus rings above the command bar's `KeelGlassBody` buttons without clipping.
@MainActor
private final class PeekCommandFocusOverlay: KeelFlippedView {
    var onDraw: ((CGRect) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityChildren() -> [Any]? { [] }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}

/// The keyboard on one button of the command bar. The bar draws the button and answers the pointer; VoiceOver finds the button in
/// the bar.
@MainActor
final class PeekCommandKeyStop: KeelFlippedView {
    var onPress: (@MainActor () -> Void)?
    var onFocusChanged: (@MainActor () -> Void)?

    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChanged?() }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChanged?() }
        return ok
    }

    override func keyDown(with event: NSEvent) {
        guard [49, 36, 76].contains(event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
            super.keyDown(with: event)
            return
        }
        // A key that is held presses once.
        if !event.isARepeat { onPress?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Focus rings are drawn unclipped above the glass bodies by `PeekCommandFocusOverlay`.
    }
}
