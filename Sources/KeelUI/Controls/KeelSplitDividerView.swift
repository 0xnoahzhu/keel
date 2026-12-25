import AppKit

/// Unified resize divider for split regions (`Trade` lower half horizontal splitter and sidebar vertical splitter, `A151`).
///
/// - Lies centered over the split hairline (`8 pt` wide/high: `4 pt` on each side), never stealing clicks from neighbouring controls.
/// - Preserves the exact grab point on `mouseDown` so the edge never jumps on the first drag movement.
/// - Lights up as a `2 pt` line in `theme.accent` while hovered or dragged; otherwise draws nothing so the underlying hairline looks unchanged.
/// - Supports double-click to reset to standard size, Escape to revert an in-flight drag, screen-frame coalescing (at most one layout per frame),
///   keyboard navigation (`Tab` focus ring, arrow keys `±16 pt`, `Home`/`End` to limits), and VoiceOver (`.splitter` with value & `±16 pt` actions).
@MainActor
public final class KeelSplitDividerView: KeelFlippedView, KeelThemeable {
    public enum Orientation: Sendable, Hashable {
        case horizontal
        case vertical
    }

    public enum Limit: Sendable, Hashable {
        case low
        case high
    }

    /// Total hit-strip thickness: `4 pt` on each side of the hairline.
    public static let stripThickness: CGFloat = 8
    /// Step size in points for keyboard arrows and VoiceOver increment/decrement.
    public static let keyboardStep: CGFloat = 16

    public let orientation: Orientation

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var accessibilityTitle: String = "" {
        didSet { setAccessibilityLabel(accessibilityTitle) }
    }

    /// Returns the currently displayed size along the controlled axis (e.g. lower-half height or sidebar width).
    public var valueProvider: (() -> CGFloat)?
    /// Returns the valid `(min...max)` range for the controlled size in the current window.
    public var boundsProvider: (() -> ClosedRange<CGFloat>)?

    public var onBeginDrag: (() -> Void)?
    public var onDrag: ((CGFloat) -> Void)?
    public var onEndDrag: ((_ cancelled: Bool, _ didMove: Bool, _ finalValue: CGFloat) -> Void)?
    public var onReset: (() -> Void)?
    public var onStep: ((CGFloat) -> Void)?
    public var onJumpToLimit: ((Limit) -> Void)?

    public private(set) var isHovered = false
    public private(set) var isDragging = false

    /// Coalesces rapid pointer moves during a drag to at most one layout per screen frame.
    public var coalescesFrames = true
    /// Uses `CADisplayLink` automatically on visible windows; tests can set `false` and drive frames via `flushDragFrame()`.
    public var drivesFramesItself = true

    private var dragStartPoint: CGPoint = .zero
    private var dragStartValue: CGFloat = 0
    private var lastReportedDragValue: CGFloat = 0
    private var didDragMove = false
    private var appliedInCurrentFrame = false
    private var pendingDragValue: CGFloat?
    private var trackingAreaRef: NSTrackingArea?
    private var frameLink: CADisplayLink?
    private var frameProxy: FrameLinkProxy?

    public init(orientation: Orientation, theme: KeelTheme = .default) {
        self.orientation = orientation
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            _ = self.cancelDrag()
            if clearHover, self.isHovered {
                self.isHovered = false
                self.needsDisplay = true
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    // MARK: - Cursor & Tracking

    override public func resetCursorRects() {
        addCursorRect(bounds, cursor: orientation == .horizontal ? .resizeUpDown : .resizeLeftRight)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreaRef == nil else { return }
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
        guard !isHovered else { return }
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        guard isHovered else { return }
        isHovered = false
        needsDisplay = true
    }

    // MARK: - Mouse Drag & Double Click

    override public func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            _ = cancelDrag()
            onReset?()
            return
        }
        dragStartPoint = event.locationInWindow
        dragStartValue = valueProvider?() ?? 0
        lastReportedDragValue = dragStartValue
        didDragMove = false
        isDragging = true
        appliedInCurrentFrame = false
        pendingDragValue = nil
        onBeginDrag?()
        KeelPointer.cancelDrag = { [weak self] in self?.cancelDrag() ?? false }
        startFrameLinkIfNeeded()
        needsDisplay = true
    }

    override public func mouseDragged(with event: NSEvent) {
        guard isDragging else { return }
        let delta: CGFloat = switch orientation {
        case .horizontal: event.locationInWindow.y - dragStartPoint.y
        case .vertical: event.locationInWindow.x - dragStartPoint.x
        }
        let proposed = dragStartValue + delta
        didDragMove = true
        if coalescesFrames && (!drivesFramesItself || frameLink != nil) {
            if !appliedInCurrentFrame {
                appliedInCurrentFrame = true
                pendingDragValue = nil
                lastReportedDragValue = proposed
                onDrag?(proposed)
            } else {
                pendingDragValue = proposed
            }
        } else {
            lastReportedDragValue = proposed
            onDrag?(proposed)
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard isDragging else { return }
        stopFrameLink()
        if let pending = pendingDragValue {
            pendingDragValue = nil
            lastReportedDragValue = pending
            onDrag?(pending)
        }
        let moved = didDragMove
        let finalValue = lastReportedDragValue
        isDragging = false
        appliedInCurrentFrame = false
        didDragMove = false
        KeelPointer.cancelDrag = nil
        isHovered = bounds.contains(convert(event.locationInWindow, from: nil))
        needsDisplay = true
        onEndDrag?(false, moved, finalValue)
        if moved {
            NSAccessibility.post(element: self, notification: .valueChanged)
        }
    }

    /// Cancels an active drag and restores the value from before `mouseDown`.
    @discardableResult
    public func cancelDrag() -> Bool {
        guard isDragging else { return false }
        stopFrameLink()
        pendingDragValue = nil
        appliedInCurrentFrame = false
        let moved = didDragMove
        let origin = dragStartValue
        isDragging = false
        didDragMove = false
        KeelPointer.cancelDrag = nil
        needsDisplay = true
        onEndDrag?(true, moved, origin)
        return true
    }

    /// Delivers any coalesced drag movement for the current display frame (at most one layout per frame).
    public func flushDragFrame() {
        guard isDragging else {
            stopFrameLink()
            return
        }
        if let pending = pendingDragValue {
            pendingDragValue = nil
            appliedInCurrentFrame = true
            lastReportedDragValue = pending
            onDrag?(pending)
        } else {
            appliedInCurrentFrame = false
        }
    }

    private func startFrameLinkIfNeeded() {
        stopFrameLink()
        guard coalescesFrames, drivesFramesItself, window?.occlusionState.contains(.visible) == true else { return }
        let proxy = FrameLinkProxy { [weak self] in self?.flushDragFrame() }
        let link = displayLink(target: proxy, selector: #selector(FrameLinkProxy.tick))
        link.add(to: .main, forMode: .common)
        frameProxy = proxy
        frameLink = link
    }

    private func stopFrameLink() {
        frameLink?.invalidate()
        frameLink = nil
        frameProxy = nil
    }

    // MARK: - Keyboard Navigation

    override public var acceptsFirstResponder: Bool { !isBeingClicked }
    override public var canBecomeKeyView: Bool { true }

    override public func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53, cancelDrag() { return }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch (orientation, event.keyCode) {
        case (.horizontal, 126): // Up
            step(by: Self.keyboardStep)
        case (.horizontal, 125): // Down
            step(by: -Self.keyboardStep)
        case (.horizontal, 115): // Home -> top limit (largest lower half)
            jump(to: .high)
        case (.horizontal, 119): // End -> bottom limit (smallest lower half)
            jump(to: .low)
        case (.vertical, 123): // Left
            step(by: -Self.keyboardStep)
        case (.vertical, 124): // Right
            step(by: Self.keyboardStep)
        case (.vertical, 115): // Home -> left limit (narrowest sidebar)
            jump(to: .low)
        case (.vertical, 119): // End -> right limit (widest sidebar)
            jump(to: .high)
        default:
            super.keyDown(with: event)
        }
    }

    private func step(by delta: CGFloat) {
        onStep?(delta)
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    private func jump(to limit: Limit) {
        onJumpToLimit?(limit)
        NSAccessibility.post(element: self, notification: .valueChanged)
    }

    // MARK: - VoiceOver

    override public func isAccessibilityElement() -> Bool { !isHidden }
    override public func accessibilityRole() -> NSAccessibility.Role? { .splitter }
    override public func accessibilityOrientation() -> NSAccessibilityOrientation {
        orientation == .horizontal ? .horizontal : .vertical
    }
    override public func accessibilityChildren() -> [Any]? { [] }

    override public func accessibilityValue() -> Any? {
        NSNumber(value: Int((valueProvider?() ?? 0).rounded()))
    }

    override public func accessibilityMinValue() -> Any? {
        boundsProvider.map { NSNumber(value: Int($0().lowerBound.rounded())) }
    }

    override public func accessibilityMaxValue() -> Any? {
        boundsProvider.map { NSNumber(value: Int($0().upperBound.rounded())) }
    }

    override public func accessibilityPerformIncrement() -> Bool {
        step(by: Self.keyboardStep)
        return true
    }

    override public func accessibilityPerformDecrement() -> Bool {
        step(by: -Self.keyboardStep)
        return true
    }

    // MARK: - Drawing

    override public func draw(_ dirtyRect: NSRect) {
        let isFocused = (window?.firstResponder === self)
        guard isHovered || isDragging || isFocused else { return }

        let lineRect: CGRect
        let ringRect: CGRect
        switch orientation {
        case .horizontal:
            let y = (bounds.height * 0.5 - 1).rounded()
            lineRect = CGRect(x: 0, y: y, width: bounds.width, height: 2)
            ringRect = CGRect(x: 4, y: y, width: max(0, bounds.width - 8), height: 2)
        case .vertical:
            let x = (bounds.width * 0.5 - 1).rounded()
            lineRect = CGRect(x: x, y: 0, width: 2, height: bounds.height)
            ringRect = CGRect(x: x, y: 4, width: 2, height: max(0, bounds.height - 8))
        }

        theme.accent.setFill()
        lineRect.fill()

        if isFocused {
            KeelDrawing.drawFocusRing(ringRect, radius: 1, color: theme.focusRing)
        }
    }
}

@MainActor
private final class FrameLinkProxy: NSObject {
    private let onTick: () -> Void

    init(onTick: @escaping () -> Void) {
        self.onTick = onTick
        super.init()
    }

    @objc func tick() { onTick() }
}
