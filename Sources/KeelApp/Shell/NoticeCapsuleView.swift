import AppKit
import CoreText
import KeelCore
import KeelDomain
import KeelUI
import QuartzCore

/// What Keel has to say, as one `KeelGlassBody` capsule that grows out of the bell to the left and goes back into it
/// (`PLAN.md` A124, A135; `parts/notice.js` and `notice.css` of the mockup). While attached to the bell, `bellGroup` hides its own
/// glass body (`showsGlassBody = false`) so the capsule and the bell share one continuous piece of Liquid Glass.
@MainActor
final class NoticeCapsuleView: KeelFlippedView, KeelThemeable {
    /// So much the search field makes room for in a narrow window, and the widest where so much is free.
    static let widest: CGFloat = 268
    static let widestInWideWindow: CGFloat = 400
    static let openDuration: TimeInterval = 0.42
    static let replaceDuration: TimeInterval = 0.34
    static let closeDuration: TimeInterval = 0.34
    static let reduceMotionDuration: TimeInterval = 0.15

    /// Before the words: 6 to the edge, the round icon of 24, and 8.
    private static let textStart: CGFloat = 38
    private static let iconSide: CGFloat = 24
    private static let capsuleHeight: CGFloat = KeelMetrics.toolbarGroupHeight

    /// Drives frame, corner, clip edge, and tint/glow from one clock; tests may inject a `TestClock`.
    var animationClock: any KeelClock = SystemClock()
    /// Whether motion is wanted in this window: not in a window that nobody sees (`PageMotion` uses the same check).
    /// Unlike `PageFold`, Reduce Motion still animates by fading in place.
    var isMotionWanted: (NSView) -> Bool = { $0.window?.occlusionState.contains(.visible) == true }

    var theme: KeelTheme {
        didSet {
            glassBody.theme = theme
            button.theme = theme.onGlass
            applyCurrentAppearance()
            needsDisplay = true
        }
    }

    /// The notice currently drawn (kept while shrinking back into the bell until closed).
    private(set) var notice: Notice?
    /// The notice currently requested (`nil` while shrinking away or idle).
    private(set) var targetNotice: Notice?

    var onOpen: ((Notice) -> Void)?
    var onAct: ((Notice) -> Void)?
    var onHover: ((Bool) -> Void)?
    /// A new one came: the bell swings and VoiceOver is told once.
    var onArrival: ((Notice) -> Void)?
    /// Called whenever `showsCapsuleSurface` changes so the toolbar keeps `bellGroup.showsGlassBody` in exact complement.
    var onSurfaceChange: (() -> Void)?
    /// Called whenever live motion updates `currentWidth` so the toolbar anchors the capsule's right edge cleanly.
    var onMotionFrame: (() -> Void)?
    /// Called when the capsule finishes retiring so the toolbar lets the search field reclaim its room.
    var onClosed: (() -> Void)?

    /// True when the capsule grows out of `bellGroup`; false during replay when `Back to Today` stands between them.
    var isAttachedToBell = true {
        didSet {
            if isAttachedToBell != oldValue {
                updateSurfaceVisibility()
                applyCurrentGeometry()
            }
        }
    }

    /// So much of its right end lies under the bell (36 when attached, 8 when standing left of Back to Today).
    var bellWidth: CGFloat = 36 {
        didSet {
            if bellWidth != oldValue {
                recalculateStageLayout()
                applyCurrentGeometry()
            }
        }
    }

    /// The single Liquid Glass body shared by the capsule and the bell while a message is out.
    let glassBody: KeelGlassBody
    /// Clips the full-width words, icon, and button at the live motion edge so nothing stands outside the glass or over the bell.
    let contentClipView = NoticeClipView()
    /// Holds the icon, words, and plain button at their full target width from the very first frame.
    let contentStageView = NoticeStageView()
    /// The one optional plain button inside the capsule (`theme.isOnGlass == true`, never glass on glass).
    let button = KeelButton(title: "", role: .plain, size: .small, glass: .none)

    /// 0 in the bell, 1 all the way out.
    private(set) var share: CGFloat = 0
    /// Live animated width of the capsule on the single clock.
    private(set) var currentWidth: CGFloat = 36
    /// Full resting width for the current notice in the available room.
    private(set) var targetWidth: CGFloat = 36
    /// Live clip edge hiding words/button before the bell (`<= fullContentWidth`).
    private(set) var currentClipWidth: CGFloat = 0
    /// Live corner radius derived from the same clock.
    private(set) var currentCornerRadius: CGFloat = 18
    /// Live opacity (`1` during normal attached motion; fades `0...1` with Reduce Motion or when detached).
    private(set) var currentOpacity: CGFloat = 0
    private(set) var isAnimating = false
    /// Messages announced to VoiceOver (for tests verifying one announcement per arrival).
    private(set) var announcedMessages: [String] = []

    /// Whether the capsule's own `KeelGlassBody` currently displays a surface (glass or plain).
    var showsCapsuleSurface: Bool { glassBody.showsSurface }
    /// Whether the capsule is currently showing or retiring.
    var isVisibleOrAnimating: Bool { notice != nil || isAnimating || !isHidden }
    /// Whether a screen display link ticker is currently attached (must be `false` once motion ends, on lock, or off-window).
    var hasActiveDisplayLink: Bool { ticker?.isRunning == true }

    private struct Transition {
        let startTime: TimeInterval
        let duration: TimeInterval
        let fromWidth: CGFloat
        let toWidth: CGFloat
        let fromShare: CGFloat
        let toShare: CGFloat
        let fromOpacity: CGFloat
        let toOpacity: CGFloat
        let fromGlassTint: NSColor?
        let toGlassTint: NSColor?
        let fromPlainFill: NSColor
        let toPlainFill: NSColor
        let isClosing: Bool
        let isReducedMotion: Bool
    }

    private var transition: Transition?
    private var ticker: DisplayLinkTicker?
    private var currentGlassTint: NSColor?
    private var currentPlainFill: NSColor?
    private var isPointerOver = false
    private var isTrackingMessagePress = false
    private var isMessagePressed = false
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme, animationClock: any KeelClock = SystemClock()) {
        self.theme = theme
        self.animationClock = animationClock
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true

        glassBody.tintsPlainFill = false
        glassBody.showsSurface = false
        glassBody.onDraw = { [weak self] rect in self?.drawHoverGlow(in: rect) }
        addSubview(glassBody)

        contentClipView.wantsLayer = true
        contentClipView.layer?.masksToBounds = true
        glassBody.contentView.addSubview(contentClipView)

        contentStageView.onDraw = { [weak self] rect in self?.drawStageContent(in: rect) }
        contentClipView.addSubview(contentStageView)

        button.theme = theme.onGlass
        button.onAction = { [weak self] in
            guard let self, let active = targetNotice ?? notice else { return }
            onAct?(active)
        }
        contentStageView.addSubview(button)

        isHidden = true
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        KeelPressEnd.watch(self) { [weak self] clearHover in self?.cancelPointerState(clearHover: clearHover) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            stopTicker()
            transition = nil
            isAnimating = false
        }
    }

    private func cancelPointerState(clearHover: Bool) {
        let hadPress = isTrackingMessagePress || isMessagePressed
        isTrackingMessagePress = false
        isMessagePressed = false
        var hoverEnded = false
        if clearHover, isPointerOver {
            isPointerOver = false
            hoverEnded = true
        }
        if hadPress || hoverEnded { glassBody.needsDisplay = true }
        if hoverEnded { onHover?(false) }
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if isAnimating {
            applyMotion(at: animationClock.uptime)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyCurrentAppearance()
    }

    // MARK: - Words and Widths

    private var titleFont: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true) }
    private var compactTitleFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .semibold, tabularDigits: true) }
    private var textFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true) }
    private func wholeFont(twoLines: Bool) -> NSFont {
        KeelTypography.systemFont(ofSize: 12, weight: twoLines ? .medium : .semibold, tabularDigits: true)
    }
    private var compactTwoLineFont: NSFont { KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false) }

    private func buttonRoom(for notice: Notice) -> CGFloat {
        guard notice.act != nil else { return 6 }
        let width: CGFloat
        if button.title == notice.actTitle, !button.isHidden {
            width = button.intrinsicContentSize.width
        } else {
            let font = KeelTypography.systemFont(ofSize: KeelControlSize.small.fontSize, weight: .regular)
            let textW = KeelTypography.measureSingleLine(notice.actTitle, font: font).width
            let pad = min(7, KeelControlSize.small.horizontalPadding)
            width = max(KeelControlSize.small.height, ceil(textW + pad * 2))
        }
        return width + 4
    }

    /// Pure width calculation for `notice` in `room`: never mutates state.
    func width(for notice: Notice?, inRoom room: CGFloat, bellWidth customBellWidth: CGFloat? = nil) -> CGFloat {
        let effectiveBellWidth = customBellWidth ?? bellWidth
        let minWidth = max(effectiveBellWidth, bounds.height > 1 ? bounds.height : Self.capsuleHeight)
        guard let notice else { return minWidth }
        let limit = min(room, Self.widestInWideWindow)
        let around = Self.textStart + buttonRoom(for: notice) + effectiveBellWidth
        let most = max(0, limit - around)
        let title = KeelTypography.measureSingleLine(notice.title, font: titleFont).width + 2
        let twoLines = title > most
        guard notice.text.isEmpty else {
            // A head that does not fit, such as the name of an option, goes on in the second line with the text behind it.
            let second = KeelTypography.measureSingleLine(notice.text, font: textFont).width + 2
            return max(minWidth, around + min(most, max(title, second)))
        }
        // Two lines of nearly the same length, so that no single word stands alone.
        return max(minWidth, around + min(most, twoLines ? (title / 2).rounded(.up) + 30 : title))
    }

    /// The width the current notice takes when `room` is free.
    func width(inRoom room: CGFloat) -> CGFloat {
        width(for: targetNotice ?? notice, inRoom: room)
    }

    private var minCapsuleWidth: CGFloat {
        max(bellWidth, bounds.height > 1 ? bounds.height : Self.capsuleHeight)
    }

    private var fullContentWidth: CGFloat {
        max(0, targetWidth - bellWidth)
    }

    // MARK: - Coming, Replacing, and Going (One Clock)

    func show(_ next: Notice?, isAnimated: Bool) {
        show(next, inRoom: nil, isAnimated: isAnimated)
    }

    func show(_ next: Notice?, inRoom room: CGFloat?, isAnimated: Bool) {
        let alreadySettled = next == targetNotice && (next == nil ? (notice == nil && !isAnimating && isHidden) : (!isAnimating && share == 1))
        if alreadySettled {
            if let room, next != nil {
                updateTargetWidth(width(for: next, inRoom: room))
            }
            return
        }

        // Capture live state right now before changing targets so replacements go on from the width and tint standing there.
        if isAnimating {
            applyMotion(at: animationClock.uptime)
        }
        let standingWidth = isVisibleOrAnimating ? currentWidth : minCapsuleWidth
        let standingShare = isVisibleOrAnimating ? share : 0
        let standingOpacity = isVisibleOrAnimating ? currentOpacity : (isAttachedToBell && !theme.reduceMotion ? 1 : 0)
        let standingGlassTint = isVisibleOrAnimating ? currentGlassTint : nil
        let standingPlainFill = isVisibleOrAnimating ? (currentPlainFill ?? theme.glassWell) : theme.glassWell

        let previousTarget = targetNotice
        let wasVisible = isVisibleOrAnimating
        // The number of an attempt that goes up is no new arrival.
        let isNew = next.map { candidate in
            guard let prev = previousTarget else { return true }
            return candidate.id != prev.id || candidate.title != prev.title
        } ?? false

        targetNotice = next

        if let next {
            notice = next
            button.isHidden = next.act == nil
            button.title = next.actTitle
            button.theme = theme.onGlass
            setAccessibilityElement(true)
            setAccessibilityLabel(next.spoken)
            toolTip = next.spoken

            let resolvedTarget: CGFloat
            if let room {
                resolvedTarget = width(for: next, inRoom: room)
            } else if bounds.width > minCapsuleWidth {
                resolvedTarget = width(for: next, inRoom: max(bounds.width, Self.widest))
            } else {
                resolvedTarget = width(for: next, inRoom: Self.widest)
            }
            targetWidth = max(minCapsuleWidth, resolvedTarget)
            recalculateStageLayout()

            if isNew { onArrival?(next) }
            // The pointer rests where the one before stood: this one is held as well.
            if isNew, isPointerOver { onHover?(true) }

            let nextGlassTint = glassTint(for: next.tone)
            let nextPlainFill = plainGround(for: next.tone)

            guard isAnimated, window != nil, isMotionWanted(self) else {
                stopTicker()
                transition = nil
                isAnimating = false
                isHidden = false
                share = 1
                currentWidth = targetWidth
                currentOpacity = 1
                currentGlassTint = nextGlassTint
                currentPlainFill = nextPlainFill
                updateSurfaceVisibility()
                applyCurrentAppearance()
                onMotionFrame?()
                applyCurrentGeometry()
                if isNew { syncPointerHoverFromWindow() }
                return
            }

            let reduced = theme.reduceMotion
            let startWidth: CGFloat
            let startOpacity: CGFloat
            let startTint: NSColor?
            let startPlain: NSColor
            if reduced {
                startWidth = targetWidth
                startOpacity = wasVisible ? standingOpacity : 0
                startTint = nextGlassTint
                startPlain = nextPlainFill
            } else if wasVisible {
                // Replacement (or reversal while closing): continue smoothly from the exact width and tint standing here.
                startWidth = max(minCapsuleWidth, standingWidth)
                startOpacity = isAttachedToBell ? 1 : standingOpacity
                startTint = standingGlassTint
                startPlain = standingPlainFill
            } else {
                startWidth = minCapsuleWidth
                startOpacity = isAttachedToBell ? 1 : 0
                startTint = nil
                startPlain = theme.glassWell
            }

            let duration: TimeInterval
            if reduced {
                duration = wasVisible && startOpacity >= 0.99 ? 0.001 : Self.reduceMotionDuration
            } else {
                duration = wasVisible ? Self.replaceDuration : Self.openDuration
            }

            let now = animationClock.uptime
            transition = Transition(
                startTime: now,
                duration: duration,
                fromWidth: startWidth,
                toWidth: targetWidth,
                fromShare: reduced ? startOpacity : (wasVisible ? max(standingShare, 0.01) : 0),
                toShare: 1,
                fromOpacity: startOpacity,
                toOpacity: 1,
                fromGlassTint: startTint,
                toGlassTint: nextGlassTint,
                fromPlainFill: startPlain,
                toPlainFill: nextPlainFill,
                isClosing: false,
                isReducedMotion: reduced
            )
            isAnimating = true
            applyMotion(at: now)
            if isAnimating { startTicker(duration: duration) }
        } else {
            // Closing back into the bell (or immediate dismissal on lock / snapshot).
            setAccessibilityElement(false)
            toolTip = nil

            guard isAnimated, window != nil, isMotionWanted(self), wasVisible else {
                finishClosing()
                return
            }

            let reduced = theme.reduceMotion
            let duration = reduced ? Self.reduceMotionDuration : Self.closeDuration
            let now = animationClock.uptime
            transition = Transition(
                startTime: now,
                duration: duration,
                fromWidth: reduced ? targetWidth : max(minCapsuleWidth, standingWidth),
                toWidth: reduced ? targetWidth : minCapsuleWidth,
                fromShare: standingShare,
                toShare: 0,
                fromOpacity: standingOpacity,
                toOpacity: reduced || !isAttachedToBell ? 0 : 1,
                fromGlassTint: standingGlassTint,
                toGlassTint: reduced ? standingGlassTint : nil,
                fromPlainFill: standingPlainFill,
                toPlainFill: reduced ? standingPlainFill : theme.glassWell,
                isClosing: true,
                isReducedMotion: reduced
            )
            isAnimating = true
            applyMotion(at: now)
            if isAnimating { startTicker(duration: duration) }
        }
    }

    /// Updates target width when the toolbar resizes or account/replay layout changes available room.
    func updateTargetWidth(_ newTargetWidth: CGFloat) {
        let clamped = max(minCapsuleWidth, newTargetWidth)
        guard abs(clamped - targetWidth) > 0.25 else { return }
        targetWidth = clamped
        recalculateStageLayout()
        if let active = transition {
            if !active.isClosing {
                transition = Transition(
                    startTime: active.startTime,
                    duration: active.duration,
                    fromWidth: active.fromWidth,
                    toWidth: clamped,
                    fromShare: active.fromShare,
                    toShare: active.toShare,
                    fromOpacity: active.fromOpacity,
                    toOpacity: active.toOpacity,
                    fromGlassTint: active.fromGlassTint,
                    toGlassTint: active.toGlassTint,
                    fromPlainFill: active.fromPlainFill,
                    toPlainFill: active.toPlainFill,
                    isClosing: false,
                    isReducedMotion: active.isReducedMotion
                )
                applyMotion(at: animationClock.uptime)
            } else if active.isReducedMotion {
                transition = Transition(
                    startTime: active.startTime,
                    duration: active.duration,
                    fromWidth: clamped,
                    toWidth: clamped,
                    fromShare: active.fromShare,
                    toShare: active.toShare,
                    fromOpacity: active.fromOpacity,
                    toOpacity: active.toOpacity,
                    fromGlassTint: active.fromGlassTint,
                    toGlassTint: active.toGlassTint,
                    fromPlainFill: active.fromPlainFill,
                    toPlainFill: active.toPlainFill,
                    isClosing: true,
                    isReducedMotion: true
                )
                applyMotion(at: animationClock.uptime)
            }
        } else if notice != nil {
            currentWidth = clamped
            applyCurrentGeometry()
        }
    }

    /// Evaluates the single-clock motion synchronously at `animationClock.uptime`. Used by screen display-link ticks and deterministic tests.
    func syncMotion() {
        guard isAnimating else { return }
        applyMotion(at: animationClock.uptime)
    }

    private func startTicker(duration: TimeInterval) {
        stopTicker()
        guard window != nil else { return }
        ticker = DisplayLinkTicker(view: self, duration: duration, clock: animationClock) { [weak self] in
            self?.syncMotion()
        }
    }

    private func stopTicker() {
        ticker?.stop()
        ticker = nil
    }

    private func applyMotion(at now: TimeInterval) {
        guard let active = transition else {
            isAnimating = false
            stopTicker()
            return
        }
        let raw = active.duration > 0 ? min(1, max(0, (now - active.startTime) / active.duration)) : 1
        let isAtEnd = raw >= 1 - 1e-5
        let progress: CGFloat = isAtEnd ? 1 : (active.isReducedMotion ? CGFloat(raw) : CGFloat(1 - pow(1 - raw, 3)))

        let liveWidth = active.fromWidth + (active.toWidth - active.fromWidth) * progress
        let liveShare = active.fromShare + (active.toShare - active.fromShare) * progress
        let liveOpacity = active.fromOpacity + (active.toOpacity - active.fromOpacity) * progress

        if active.isClosing && isAtEnd {
            finishClosing()
            return
        }

        share = liveShare
        currentWidth = max(minCapsuleWidth, liveWidth)
        currentOpacity = max(0, min(1, liveOpacity))
        currentGlassTint = Self.blendOptionalColor(from: active.fromGlassTint, to: active.toGlassTint, fraction: progress)
        currentPlainFill = Self.blendColor(from: active.fromPlainFill, to: active.toPlainFill, fraction: progress)

        let visibleNow = currentOpacity > 0.001
        isHidden = !visibleNow
        alphaValue = currentOpacity

        if isAtEnd {
            transition = nil
            isAnimating = false
            stopTicker()
        }

        updateSurfaceVisibility()
        applyCurrentAppearance()
        onMotionFrame?()
        applyCurrentGeometry()
        if isAtEnd, !active.isClosing {
            syncPointerHoverFromWindow()
        }
    }

    /// Holds a newly arrived capsule when the pointer is already resting over its message area (excluding the bell button
    /// itself so clicking the bell and closing its popover does not trap the returning notice).
    private func syncPointerHoverFromWindow() {
        guard !isPointerOver, notice != nil, !isHidden, let window, bounds.width > 0, bounds.height > 0 else { return }
        let local = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        let messageLimit = isAttachedToBell ? max(0, bounds.width - bellWidth) : bounds.width
        if local.x >= 0, local.x < messageLimit, local.y >= 0, local.y <= bounds.height {
            isPointerOver = true
            onHover?(true)
        }
    }

    private func finishClosing() {
        stopTicker()
        transition = nil
        isAnimating = false
        share = 0
        currentWidth = minCapsuleWidth
        currentClipWidth = 0
        currentOpacity = 0
        currentGlassTint = nil
        currentPlainFill = nil
        notice = nil
        targetNotice = nil
        isTrackingMessagePress = false
        isMessagePressed = false
        alphaValue = 1
        isHidden = true
        setAccessibilityElement(false)
        updateSurfaceVisibility()
        applyCurrentAppearance()
        applyCurrentGeometry()
        if isPointerOver {
            isPointerOver = false
            onHover?(false)
        }
        onClosed?()
        superview?.needsLayout = true
    }

    private func updateSurfaceVisibility() {
        let shouldShow = !isHidden && currentOpacity > 0.001 && notice != nil
        if glassBody.showsSurface != shouldShow {
            glassBody.showsSurface = shouldShow
            onSurfaceChange?()
        }
    }

    private func applyCurrentAppearance() {
        glassBody.tint = currentGlassTint
        glassBody.plainFill = currentPlainFill ?? (notice.map { plainGround(for: $0.tone) } ?? theme.glassWell)
        glassBody.needsDisplay = true
        contentStageView.needsDisplay = true
    }

    private func recalculateStageLayout() {
        let h = bounds.height > 1 ? bounds.height : Self.capsuleHeight
        let stageW = fullContentWidth
        contentStageView.frame = CGRect(x: 0, y: 0, width: stageW, height: h)
        let btnSize = button.intrinsicContentSize
        button.frame = CGRect(
            x: max(0, stageW - 2 - btnSize.width),
            y: ((h - btnSize.height) / 2).rounded(),
            width: btnSize.width,
            height: btnSize.height
        )
        contentStageView.needsDisplay = true
    }

    private func applyCurrentGeometry() {
        let h = bounds.height > 1 ? bounds.height : Self.capsuleHeight
        let w = max(minCapsuleWidth, currentWidth)
        currentCornerRadius = min(w, h) * 0.5
        if theme.reduceMotion {
            currentClipWidth = fullContentWidth
        } else {
            currentClipWidth = min(fullContentWidth, max(0, w - bellWidth))
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glassBody.frame = CGRect(x: 0, y: 0, width: w, height: h)
        glassBody.cornerRadius = currentCornerRadius
        glassBody.layoutSubtreeIfNeeded()
        contentClipView.frame = CGRect(x: 0, y: 0, width: currentClipWidth, height: h)
        contentStageView.frame = CGRect(x: 0, y: 0, width: fullContentWidth, height: h)
        CATransaction.commit()

        glassBody.needsDisplay = true
        contentStageView.needsDisplay = true
    }

    // MARK: - Layout and Drawing

    override func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }
        if !isAnimating, notice != nil, abs(targetWidth - bounds.width) > 0.25, bounds.width >= minCapsuleWidth {
            targetWidth = bounds.width
            currentWidth = bounds.width
            recalculateStageLayout()
        } else {
            recalculateStageLayout()
        }
        applyCurrentGeometry()
    }

    private func drawHoverGlow(in rect: CGRect) {
        guard let active = targetNotice ?? notice,
              rect.width > 0, rect.height > 0,
              !theme.isWindowInactive,
              active.goal != .nothing,
              isPointerOver || isMessagePressed else { return }
        let radius = min(currentCornerRadius, min(rect.width, rect.height) * 0.5)
        let baseGlow = isMessagePressed ? theme.glassPress : theme.glassGlow
        let glow = baseGlow.withAlphaComponent(baseGlow.alphaComponent * max(0, min(1, share)))
        KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
    }

    private func drawStageContent(in rect: CGRect) {
        guard let notice, currentClipWidth > 0.5, let context = NSGraphicsContext.current else { return }
        context.saveGraphicsState()
        defer { context.restoreGraphicsState() }

        // Clip to both the live capsule rounded rect and the live content clip edge so no pixel ever stands outside the glass.
        let pillRect = CGRect(x: 0, y: 0, width: max(currentWidth, 0), height: rect.height)
        NSBezierPath(roundedRect: pillRect, xRadius: currentCornerRadius, yRadius: currentCornerRadius).addClip()
        NSBezierPath(rect: CGRect(x: 0, y: 0, width: currentClipWidth, height: rect.height)).addClip()

        let circle = CGRect(x: 6, y: (rect.height - Self.iconSide) / 2, width: Self.iconSide, height: Self.iconSide)
        KeelDrawing.fillRoundedRect(circle, radius: Self.iconSide / 2, color: iconBadgeFill(for: notice.tone))
        if let icon = KeelIcon.named(notice.symbolName) {
            KeelDrawing.drawIcon(icon, box: 15, in: circle, color: iconInk(for: notice.tone))
        }

        let textWidth = rect.width - Self.textStart - buttonRoom(for: notice)
        guard textWidth > 8 else { return }

        let headColor = headInk()
        func line(_ y: CGFloat, _ height: CGFloat) -> CGRect { CGRect(x: Self.textStart, y: y, width: textWidth, height: height) }
        let middle = rect.height / 2
        let kept = arrangement.flatMap { $0.notice == notice && $0.textWidth == textWidth && $0.middle == middle ? $0 : nil }
        let arranged = kept ?? arrange(notice, textWidth: textWidth, middle: middle)
        arrangement = arranged

        switch arranged.looks {
        case .title(let title):
            KeelTypography.drawSingleLine(title, in: line(middle - 7.5, 15), font: wholeFont(twoLines: false), color: headColor)
        case .headAndText(let head, let headFont, let text):
            KeelTypography.drawSingleLine(head, in: line(middle - 14.5, 15), font: headFont, color: headColor)
            KeelTypography.drawSingleLine(text, in: line(middle + 0.5, 14), font: textFont, color: secondaryInk())
        case .twoLines(let chosen):
            DrawnTextRecorder.note(DrawnText(
                text: chosen.text,
                availableSize: chosen.place.size,
                neededSize: chosen.layout.needed,
                isWrapped: true,
                lines: chosen.layout.lines
            ))
            (chosen.layout.rendered as NSString).draw(
                with: chosen.place,
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                attributes: [.font: chosen.font, .foregroundColor: headColor, .paragraphStyle: Self.twoLineStyle]
            )
        }
    }

    // MARK: - What Fits

    private enum Looks {
        case title(String)
        case headAndText(head: String, headFont: NSFont, text: String)
        case twoLines(TwoLineChoice)
    }

    /// How the words of a notice stand in the room for them; the ink does not count.
    private struct Arrangement {
        let notice: Notice
        let textWidth: CGFloat
        let middle: CGFloat
        let looks: Looks
    }

    /// Kept: a capsule that slides draws its words in every frame.
    private var arrangement: Arrangement?

    private static let twoLineStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        (style.minimumLineHeight, style.maximumLineHeight) = (14, 14)
        return style
    }()

    /// All of the words, below a head or as one text over both lines; where neither holds them, without their last parts (A191).
    private func arrange(_ notice: Notice, textWidth: CGFloat, middle: CGFloat) -> Arrangement {
        func headFont(_ title: String) -> NSFont? {
            [titleFont, compactTitleFont].first { KeelTypography.measureSingleLine(title, font: $0).width + 2 <= textWidth }
        }
        func onOneLineEach(_ title: String, _ text: String) -> Looks? {
            guard !text.isEmpty else {
                return KeelTypography.measureSingleLine(title, font: titleFont).width + 2 <= textWidth ? .title(title) : nil
            }
            guard let headFont = headFont(title), KeelTypography.measureSingleLine(text, font: textFont).width <= textWidth else { return nil }
            return .headAndText(head: title, headFont: headFont, text: text)
        }
        func overBoth(_ title: String, _ text: String) -> (looks: Looks, holds: Bool) {
            let place = CGRect(x: Self.textStart, y: middle - 14, width: textWidth, height: 28)
            var places: [(CGRect, NSFont)] = [(place, wholeFont(twoLines: true)), (place, compactTwoLineFont)]
            if notice.act == nil {
                // Use the inner air beside the icon and bell glyph before allowing a long option name to clip or tear.
                places.append((CGRect(x: Self.textStart - 3, y: place.minY, width: place.width + 7, height: place.height), compactTwoLineFont))
            }
            // The dot between two parts ends a line and never begins one.
            let words = KeelTypography.withoutHidden(Notice.spoken(title, text)).replacing(" \u{00B7} ", with: "\u{00A0}\u{00B7} ")
            let choice = Self.chooseTwoLineLayout(for: words, in: places, style: Self.twoLineStyle)
            return (.twoLines(choice), choice.layout.fitsTwoLines)
        }
        func looks() -> Looks {
            if let whole = onOneLineEach(notice.title, notice.text) { return whole }
            // A state that stays keeps its head and its second line; anything else says all it can first.
            if notice.stays, let shorter = notice.shorter, !shorter.isEmpty, let short = onOneLineEach(notice.title, shorter) { return short }
            let whole = overBoth(notice.title, notice.text)
            if whole.holds { return whole.looks }
            for words in notice.shorterWords {
                if let short = onOneLineEach(words.title, words.text) { return short }
                let short = overBoth(words.title, words.text)
                if short.holds { return short.looks }
            }
            // IBKR's own words can be longer than any capsule.
            return headFont(notice.title).flatMap { notice.text.isEmpty ? nil : .headAndText(head: notice.title, headFont: $0, text: notice.text) }
                ?? whole.looks
        }
        return Arrangement(notice: notice, textWidth: textWidth, middle: middle, looks: looks())
    }

    private static let trailingPunctuation: Set<Character> = [
        ".", ",", ":", ";", "!", "?", ")", "]",
        "\u{FF0C}", "\u{3002}", "\u{FF1A}", "\u{FF1B}", "\u{FF01}", "\u{FF1F}", "\u{FF09}"
    ]

    private struct TwoLineLayout {
        let rendered: String
        let lines: [String]
        let needed: CGSize
        let toreWord: Bool
        let fitsTwoLines: Bool
    }

    private struct TwoLineChoice {
        let text: String
        let place: CGRect
        let font: NSFont
        let layout: TwoLineLayout
    }

    /// The first place and font that hold the text whole; else the first that holds it; else the last.
    private static func chooseTwoLineLayout(for text: String, in places: [(CGRect, NSFont)], style: NSParagraphStyle) -> TwoLineChoice {
        let choices = places.lazy.map { place, font in
            TwoLineChoice(text: text, place: place, font: font, layout: evaluateTwoLineLayout(
                text: text, attributes: [.font: font, .paragraphStyle: style], width: place.width, maxHeight: place.height
            ))
        }
        var last = choices[0], holding: TwoLineChoice?
        for choice in choices {
            if choice.layout.fitsTwoLines, !choice.layout.toreWord { return choice }
            if choice.layout.fitsTwoLines, holding == nil { holding = choice }
            last = choice
        }
        return holding ?? last
    }

    /// Indivisible spans that must not be torn across lines: Chinese option rights (put/call), Chinese dates, numbers, and ASCII symbols/words.
    private static func indivisibleRanges(in text: String) -> [Range<String.Index>] {
        let pattern = #/\d{4}\u{5E74}\d{1,2}\u{6708}\d{1,2}\u{65E5}|\d{1,2}\u{6708}\d{1,2}\u{65E5}|\u{770B}[\u{8DCC}\u{6DA8}]|[A-Za-z0-9]+(?:[.,:'][A-Za-z0-9]+)*/#
        return text.matches(of: pattern).map(\.range)
    }

    /// Evaluates how `text` breaks into at most two lines in `width`, ending the first line before any indivisible token
    /// that would be torn whenever the second line still holds the entire rest whole; else keeps CoreText's break.
    private static func evaluateTwoLineLayout(
        text: String,
        attributes: [NSAttributedString.Key: Any],
        width: CGFloat,
        maxHeight: CGFloat
    ) -> TwoLineLayout {
        func measure(_ s: String) -> (lines: [String], needed: CGSize) {
            let lines = laidOutLines(of: s, attributes: attributes, width: width)
            let size = (s as NSString).boundingRect(
                with: CGSize(width: width, height: 400),
                options: .usesLineFragmentOrigin,
                attributes: attributes
            ).size
            return (lines, size)
        }

        let attr = NSAttributedString(string: text, attributes: attributes)
        let setter = CTTypesetterCreateWithAttributedString(attr)
        let ns = text as NSString
        let naturalUTF16 = CTTypesetterSuggestLineBreak(setter, 0, Double(width))
        guard naturalUTF16 > 0, naturalUTF16 < ns.length,
              let naturalIndex = Range(NSRange(location: 0, length: naturalUTF16), in: text)?.upperBound else {
            let m = measure(text)
            return TwoLineLayout(
                rendered: text,
                lines: m.lines,
                needed: m.needed,
                toreWord: false,
                fitsTwoLines: m.lines.count <= 2 && m.needed.height <= maxHeight + 0.5
            )
        }

        let ranges = indivisibleRanges(in: text)
        func tornRange(at idx: String.Index) -> Range<String.Index>? {
            ranges.first { $0.lowerBound < idx && idx < $0.upperBound }
        }

        var adjusted = naturalIndex
        while adjusted > text.startIndex {
            if let torn = tornRange(at: adjusted) {
                adjusted = torn.lowerBound
                continue
            }
            if adjusted < text.endIndex, trailingPunctuation.contains(text[adjusted]) {
                adjusted = text.index(before: adjusted)
                continue
            }
            break
        }

        if adjusted != naturalIndex, adjusted > text.startIndex {
            let first = text[..<adjusted].trimmingCharacters(in: .whitespaces)
            let second = text[adjusted...].trimmingCharacters(in: .whitespaces)
            if !first.isEmpty, !second.isEmpty {
                let candidate = "\(first)\n\(second)"
                let m = measure(candidate)
                if m.lines.count <= 2 && m.needed.height <= maxHeight + 0.5 {
                    return TwoLineLayout(
                        rendered: candidate,
                        lines: m.lines,
                        needed: m.needed,
                        toreWord: false,
                        fitsTwoLines: true
                    )
                }
            }
        }

        let m = measure(text)
        return TwoLineLayout(
            rendered: text,
            lines: m.lines,
            needed: m.needed,
            toreWord: tornRange(at: naturalIndex) != nil,
            fitsTwoLines: m.lines.count <= 2 && m.needed.height <= maxHeight + 0.5
        )
    }

    /// Extracts the exact lines CoreText lays out for `string` with `attributes` inside `width`.
    static func laidOutLines(of string: String, attributes: [NSAttributedString.Key: Any], width: CGFloat) -> [String] {
        guard !string.isEmpty, width > 0 else { return [] }
        let attr = NSAttributedString(string: string, attributes: attributes)
        let framesetter = CTFramesetterCreateWithAttributedString(attr)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: 400), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: attr.length), path, nil)
        let ctLines = CTFrameGetLines(frame) as? [CTLine] ?? []
        let ns = string as NSString
        return ctLines.map { line in
            let range = CTLineGetStringRange(line)
            return ns.substring(with: NSRange(location: range.location, length: range.length))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !$0.isEmpty }
    }

    // MARK: - Tone Colours (Glass & Plain)

    /// Plain ground of `A124` (used for Reduce Transparency, Increase Contrast, and snapshots), resolved dynamically per appearance.
    private func plainGround(for tone: Notice.Tone) -> NSColor {
        let activeTheme = theme
        return NSColor(name: nil) { appearance in
            var resolved = activeTheme.controlFill
            appearance.performAsCurrentDrawingAppearance {
                let plain = activeTheme.controlFill
                resolved = switch tone {
                case .info, .good: activeTheme.background.blended(withFraction: 0.13, of: activeTheme.text) ?? plain
                case .warning: activeTheme.background.blended(withFraction: 0.22, of: activeTheme.warning) ?? plain
                case .error: activeTheme.background.blended(withFraction: 0.24, of: activeTheme.danger) ?? plain
                }
            }
            return resolved
        }
    }

    /// Real Liquid Glass tint calibrated for dark ground, light ground, and bright charts scrolled underneath.
    private func glassTint(for tone: Notice.Tone) -> NSColor {
        switch tone {
        case .info, .good:
            return NSColor(name: nil) { appearance in
                Self.isDarkAppearance(appearance)
                    ? NSColor(srgbRed: 0.205, green: 0.205, blue: 0.235, alpha: 0.74)
                    : NSColor(srgbRed: 0.96, green: 0.97, blue: 0.96, alpha: 0.66)
            }
        case .warning:
            return NSColor(name: nil) { appearance in
                Self.isDarkAppearance(appearance)
                    ? NSColor(srgbRed: 0.36, green: 0.27, blue: 0.16, alpha: 0.72)
                    : NSColor(srgbRed: 0.87, green: 0.81, blue: 0.71, alpha: 0.74)
            }
        case .error:
            return NSColor(name: nil) { appearance in
                Self.isDarkAppearance(appearance)
                    ? NSColor(srgbRed: 0.40, green: 0.15, blue: 0.16, alpha: 0.74)
                    : NSColor(srgbRed: 0.95, green: 0.82, blue: 0.81, alpha: 0.76)
            }
        }
    }

    private func headInk() -> NSColor {
        theme.onGlass.text
    }

    /// Opaque secondary ink calibrated for >= 4.5:1 contrast over dark glass, light glass, and bright charts below.
    private func secondaryInk() -> NSColor {
        let highContrast = theme.increaseContrast
        return NSColor(name: nil) { appearance in
            if Self.isDarkAppearance(appearance) {
                return highContrast
                    ? NSColor(srgbRed: 0.92, green: 0.92, blue: 0.95, alpha: 1)
                    : NSColor(srgbRed: 0.84, green: 0.84, blue: 0.88, alpha: 1)
            }
            return highContrast
                ? NSColor(srgbRed: 0.08, green: 0.08, blue: 0.10, alpha: 1)
                : NSColor(srgbRed: 0.22, green: 0.22, blue: 0.25, alpha: 1)
        }
    }

    /// Icon badge disc fill ensuring >= 3:1 icon contrast across dark, light, and bright chart backdrops.
    private func iconBadgeFill(for tone: Notice.Tone) -> NSColor {
        if glassBody.isPlain {
            return iconInk(for: tone).withAlphaComponent(tone == .info ? 0.12 : 0.22)
        }
        return NSColor(name: nil) { appearance in
            let isDark = Self.isDarkAppearance(appearance)
            switch tone {
            case .info:
                return isDark
                    ? NSColor(srgbRed: 0.16, green: 0.16, blue: 0.20, alpha: 0.72)
                    : NSColor(srgbRed: 0.90, green: 0.92, blue: 0.91, alpha: 0.86)
            case .good:
                return isDark
                    ? NSColor(srgbRed: 0.09, green: 0.22, blue: 0.15, alpha: 0.84)
                    : NSColor(srgbRed: 0.85, green: 0.94, blue: 0.89, alpha: 0.90)
            case .warning:
                return isDark
                    ? NSColor(srgbRed: 0.23, green: 0.16, blue: 0.06, alpha: 0.86)
                    : NSColor(srgbRed: 0.98, green: 0.93, blue: 0.82, alpha: 0.92)
            case .error:
                return isDark
                    ? NSColor(srgbRed: 0.27, green: 0.08, blue: 0.09, alpha: 0.86)
                    : NSColor(srgbRed: 0.99, green: 0.89, blue: 0.88, alpha: 0.92)
            }
        }
    }

    private func iconInk(for tone: Notice.Tone) -> NSColor {
        switch tone {
        case .info:
            return theme.onGlass.text
        case .good:
            return NSColor(name: nil) { appearance in
                Self.isDarkAppearance(appearance)
                    ? NSColor(srgbRed: 0.40, green: 0.88, blue: 0.60, alpha: 1)
                    : NSColor(srgbRed: 0.06, green: 0.37, blue: 0.19, alpha: 1)
            }
        case .warning:
            return NSColor(name: nil) { appearance in
                Self.isDarkAppearance(appearance)
                    ? NSColor(srgbRed: 0.96, green: 0.75, blue: 0.38, alpha: 1)
                    : NSColor(srgbRed: 0.46, green: 0.28, blue: 0.02, alpha: 1)
            }
        case .error:
            return NSColor(name: nil) { appearance in
                Self.isDarkAppearance(appearance)
                    ? NSColor(srgbRed: 1.00, green: 0.54, blue: 0.50, alpha: 1)
                    : NSColor(srgbRed: 0.62, green: 0.13, blue: 0.09, alpha: 1)
            }
        }
    }

    private static func isDarkAppearance(_ appearance: NSAppearance) -> Bool {
        let match = appearance.bestMatch(from: [.darkAqua, .aqua, .accessibilityHighContrastDarkAqua, .accessibilityHighContrastAqua])
        return match == .darkAqua || match == .accessibilityHighContrastDarkAqua
    }

    private static func blendOptionalColor(from: NSColor?, to: NSColor?, fraction: CGFloat) -> NSColor? {
        let t = max(0, min(1, fraction))
        if from == nil, to == nil { return nil }
        if t <= 0.001 { return from }
        if t >= 0.999 { return to }
        return NSColor(name: nil) { appearance in
            var result: NSColor = .clear
            appearance.performAsCurrentDrawingAppearance {
                if let from, let to {
                    let a = from.usingColorSpace(.sRGB) ?? from
                    let b = to.usingColorSpace(.sRGB) ?? to
                    let r = a.redComponent + (b.redComponent - a.redComponent) * t
                    let g = a.greenComponent + (b.greenComponent - a.greenComponent) * t
                    let bl = a.blueComponent + (b.blueComponent - a.blueComponent) * t
                    let al = a.alphaComponent + (b.alphaComponent - a.alphaComponent) * t
                    result = NSColor(srgbRed: r, green: g, blue: bl, alpha: al)
                } else if let to {
                    let b = to.usingColorSpace(.sRGB) ?? to
                    result = b.withAlphaComponent(b.alphaComponent * t)
                } else if let from {
                    let a = from.usingColorSpace(.sRGB) ?? from
                    result = a.withAlphaComponent(a.alphaComponent * (1 - t))
                }
            }
            return result
        }
    }

    private static func blendColor(from: NSColor, to: NSColor, fraction: CGFloat) -> NSColor {
        let t = max(0, min(1, fraction))
        if t <= 0.001 { return from }
        if t >= 0.999 { return to }
        return NSColor(name: nil) { appearance in
            var result = to
            appearance.performAsCurrentDrawingAppearance {
                let a = from.usingColorSpace(.sRGB) ?? from
                let b = to.usingColorSpace(.sRGB) ?? to
                let r = a.redComponent + (b.redComponent - a.redComponent) * t
                let g = a.greenComponent + (b.greenComponent - a.greenComponent) * t
                let bl = a.blueComponent + (b.blueComponent - a.blueComponent) * t
                let al = a.alphaComponent + (b.alphaComponent - a.alphaComponent) * t
                result = NSColor(srgbRed: r, green: g, blue: bl, alpha: al)
            }
            return result
        }
    }

    // MARK: - Pointer and VoiceOver

    override var mouseDownCanMoveWindow: Bool { false }

    private func isInMessageArea(_ point: NSPoint) -> Bool {
        guard bounds.contains(point) else { return false }
        if isAttachedToBell, point.x >= bounds.width - bellWidth { return false }
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, !isHidden, targetNotice != nil, share > 0.5 else { return nil }
        let place = convert(point, from: superview)
        guard isInMessageArea(place) else { return nil }
        if !button.isHidden, contentClipView.frame.contains(place) {
            let pointInStage = convert(place, to: contentStageView)
            if let buttonHit = button.hitTest(pointInStage) {
                return buttonHit
            }
        }
        return glassBody.contentView
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        guard bounds.width > 0, bounds.height > 0 else {
            trackingAreaRef = nil
            return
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

    override func mouseEntered(with event: NSEvent) {
        guard notice != nil else { return }
        isPointerOver = true
        glassBody.needsDisplay = true
        onHover?(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard isPointerOver || isMessagePressed else { return }
        let wasHover = isPointerOver
        isPointerOver = false
        isMessagePressed = false
        glassBody.needsDisplay = true
        if wasHover { onHover?(false) }
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        guard targetNotice != nil, isInMessageArea(local) else { return }
        isTrackingMessagePress = true
        isMessagePressed = true
        glassBody.needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isTrackingMessagePress else { return }
        let inside = isInMessageArea(convert(event.locationInWindow, from: nil))
        if isMessagePressed != inside {
            isMessagePressed = inside
            glassBody.needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isTrackingMessagePress else { return }
        isTrackingMessagePress = false
        isMessagePressed = false
        glassBody.needsDisplay = true
        let local = convert(event.locationInWindow, from: nil)
        guard !isHiddenOrHasHiddenAncestor, let active = targetNotice, isInMessageArea(local) else { return }
        onOpen?(active)
    }

    override func accessibilityPerformPress() -> Bool {
        guard let active = targetNotice ?? notice else { return false }
        onOpen?(active)
        return true
    }

    override func accessibilityChildren() -> [Any]? {
        button.isHidden || targetNotice == nil ? [] : [button]
    }

    /// VoiceOver says it once: a warning at once, anything else when it has finished its sentence.
    func announce(_ notice: Notice) {
        guard let window else { return }
        announcedMessages.append(notice.spoken)
        if announcedMessages.count > 32 {
            announcedMessages.removeFirst(announcedMessages.count - 32)
        }
        let priority: NSAccessibilityPriorityLevel = notice.isGrave ? .high : .medium
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: notice.spoken, .priority: priority.rawValue
        ])
    }
}

/// Clips the notice content to the live glass reveal width.
@MainActor
final class NoticeClipView: KeelFlippedView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
}

/// Draws the icon and full-width words of a notice on top of `KeelGlassBody` without shrinking or re-wrapping during motion.
@MainActor
final class NoticeStageView: KeelFlippedView {
    var onDraw: ((CGRect) -> Void)? {
        didSet { needsDisplay = true }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}
