import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Horizontal expiration strip as one glass capsule with a gliding grey `KeelGlassLens` under the chosen expiry,
/// `←` / `→` window paging, DTE, `±$` expected move in Menlo, and earnings badge (`PLAN.md` A07, A153, `design/docs/LIQUID-GLASS-RULES.md`, section 0).
@MainActor
public final class OptionExpiryStripView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    public static let stripHeight: CGFloat = 38
    public static let chipHeight: CGFloat = 28
    public static let preferredChipWidth: CGFloat = 140
    public static let minimumChipWidth: CGFloat = 116
    public static let chipSpacing: CGFloat = 0
    /// The same as `KeelMetrics.chipLensInset`; the model counts with it how many expiries fit.
    private static let barInset: CGFloat = CGFloat(OptionExpiryStripMetrics.barInset)

    public var strip: OptionExpiryStrip {
        didSet {
            guard strip != oldValue else { return }
            syncArrowButtons()
            let layoutChanged = strip.chips.map(\.id) != oldValue.chips.map(\.id)
                || strip.chips.map(\.title) != oldValue.chips.map(\.title)
                || strip.chips.map(\.daysText) != oldValue.chips.map(\.daysText)
                || strip.chips.map(\.moveText) != oldValue.chips.map(\.moveText)
                || strip.chips.map(\.hasEarnings) != oldValue.chips.map(\.hasEarnings)
                || strip.canGoBack != oldValue.canGoBack
                || strip.canGoOn != oldValue.canGoOn
                || strip.showsDays != oldValue.showsDays
                || strip.arrowSize != oldValue.arrowSize
            if layoutChanged {
                needsLayout = true
            } else {
                refreshLiveChips(glide: true)
            }
        }
    }

    public var earningsBadgeText: String {
        didSet {
            guard earningsBadgeText != oldValue else { return }
            needsLayout = true
            wordsView.needsDisplay = true
        }
    }

    public var earlierExpiriesHelp: String {
        didSet { prevButton.toolTip = earlierExpiriesHelp }
    }

    public var laterExpiriesHelp: String {
        didSet { nextButton.toolTip = laterExpiriesHelp }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            prevButton.theme = theme
            nextButton.theme = theme
            bar.theme = theme
            bar.tintsPlainFill = false
            bar.tint = theme.choiceGround
            bar.plainFill = theme.plainChoiceGround
            lens.theme = theme
            wordsView.needsDisplay = true
        }
    }

    public var onSelectExpiry: ((String) -> Void)?
    public var onScrollExpiries: ((Int) -> Void)?

    public let prevButton: KeelIconButton
    public let nextButton: KeelIconButton
    let bar: KeelGlassBody
    let lens: KeelGlassLens
    private let wordsView = ExpiryStripPaintView()

    private struct ChipForm: Equatable {
        let padding: CGFloat
        let gap: CGFloat
        let showsDays: Bool
    }

    public var fullChipWidth: CGFloat? {
        didSet {
            guard fullChipWidth != oldValue else { return }
            needsLayout = true
        }
    }

    public var compactChipWidth: CGFloat? {
        didSet {
            guard compactChipWidth != oldValue else { return }
            needsLayout = true
        }
    }

    private var chipForm = standardForm
    private static let standardForm = ChipForm(padding: 8, gap: 5, showsDays: true)
    private static let compactForm = ChipForm(padding: 8, gap: 5, showsDays: false)
    private var chipFrames: [(id: String, frame: CGRect, chip: OptionExpiryChip)] = []
    private var barFrame: CGRect = .zero
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)
    private var hoveredChipId: String?
    private var pressedChipId: String?
    private static let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: true)
    private static let daysFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
    private static let moveFont = KeelTypography.figures(ofSize: 11, weight: .regular)
    private static let selectedMoveFont = KeelTypography.figures(ofSize: 11, weight: .semibold)
    private var badgeWidth: CGFloat { max(OptionsLook.tagHeight, OptionsLook.tagWidth(earningsBadgeText)) }

    /// The tag of the earnings stands at the right end of its chip.
    private func badgeRect(in chip: CGRect) -> CGRect {
        CGRect(
            x: chip.maxX - chipForm.padding - badgeWidth, y: chip.midY - OptionsLook.tagHeight * 0.5,
            width: badgeWidth, height: OptionsLook.tagHeight
        )
    }
    private var trackingAreaRef: NSTrackingArea?

    public init(
        strip: OptionExpiryStrip,
        earningsBadgeText: String = "E",
        earlierExpiriesHelp: String = "",
        laterExpiriesHelp: String = "",
        theme: KeelTheme = .default
    ) {
        self.strip = strip
        self.earningsBadgeText = earningsBadgeText
        self.earlierExpiriesHelp = earlierExpiriesHelp
        self.laterExpiriesHelp = laterExpiriesHelp
        self.theme = theme
        self.prevButton = KeelIconButton(
            symbolName: "chevron.left",
            accessibilityTitle: earlierExpiriesHelp,
            sizeStyle: .regular24,
            isEnabled: strip.canGoBack,
            theme: theme
        )
        self.nextButton = KeelIconButton(
            symbolName: "chevron.right",
            accessibilityTitle: laterExpiriesHelp,
            sizeStyle: .regular24,
            isEnabled: strip.canGoOn,
            theme: theme
        )
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.choiceGround, isInteractive: false, theme: theme)
        self.bar.tintsPlainFill = false
        self.bar.plainFill = theme.plainChoiceGround
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)

        bar.tintsPlainFill = false
        bar.plainFill = theme.plainChoiceGround
        wordsView.onDraw = { [weak self] _ in self?.drawWords() }

        prevButton.toolTip = earlierExpiriesHelp
        nextButton.toolTip = laterExpiriesHelp
        prevButton.onAction = { [weak self] in
            self?.onScrollExpiries?(-1)
        }
        nextButton.onAction = { [weak self] in
            self?.onScrollExpiries?(1)
        }

        addSubview(bar)
        addSubview(lens)
        addSubview(wordsView)
        addSubview(prevButton)
        addSubview(nextButton)
        syncArrowButtons()
        clipsToBounds = false

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let changed = self.pressedChipId != nil || (clearHover && self.hoveredChipId != nil)
            self.pressedChipId = nil
            if clearHover {
                self.hoveredChipId = nil
                self.toolTip = nil
                self.hasPlacedLens = false
            }
            if changed { self.wordsView.needsDisplay = true }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: Self.stripHeight)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override public func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0, !chipFrames.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    /// Visible circle rect of the earlier-expiries arrow in `OptionExpiryStripView` coordinates.
    public var prevArrowVisualFrame: CGRect {
        prevButton.convert(prevButton.visualBounds, to: self)
    }

    /// Visible circle rect of the later-expiries arrow in `OptionExpiryStripView` coordinates.
    public var nextArrowVisualFrame: CGRect {
        nextButton.convert(nextButton.visualBounds, to: self)
    }

    /// Returns the frame of a visible expiration chip in `OptionExpiryStripView` coordinates.
    public func chipFrame(forExpiryId id: String) -> CGRect? {
        chipFrames.first(where: { $0.id == id })?.frame
    }

    /// Programmatically activates an expiration chip if visible.
    @discardableResult
    public func selectChip(id: String) -> Bool {
        guard strip.chips.contains(where: { $0.id == id }) else { return false }
        onSelectExpiry?(id)
        return true
    }

    private var showsPagingArrows: Bool {
        strip.canGoBack || strip.canGoOn
    }

    private func syncArrowButtons() {
        let showArrows = showsPagingArrows
        prevButton.isHidden = !showArrows
        nextButton.isHidden = !showArrows
        prevButton.isEnabled = strip.canGoBack
        nextButton.isEnabled = strip.canGoOn
        prevButton.accessibilityTitle = earlierExpiriesHelp
        nextButton.accessibilityTitle = laterExpiriesHelp
    }

    /// Equal chip width needed so every visible non-earnings chip shows its days with comfortable padding and gaps (`A158`).
    /// Independent of `hasEarnings` so late earnings arrivals never shift chips (`chain-19`).
    public static func requiredChipWidth(for chips: [OptionExpiryChip]) -> CGFloat {
        guard !chips.isEmpty else { return preferredChipWidth }
        let needed = chips.map { chipWidth($0, in: standardForm) }.max() ?? preferredChipWidth
        return max(preferredChipWidth, needed)
    }

    /// Equal chip width needed when a narrow pane drops days to fit two expiries with date and expected move whole (`A159`).
    /// Independent of `hasEarnings` so late earnings arrivals never shift chips (`chain-19`).
    public static func compactChipWidth(for chips: [OptionExpiryChip]) -> CGFloat {
        guard !chips.isEmpty else { return minimumChipWidth }
        return chips.map { chipWidth($0, in: compactForm) }.max() ?? minimumChipWidth
    }

    private static func chipWidth(_ chip: OptionExpiryChip, in form: ChipForm) -> CGFloat {
        let titleW = ceil(KeelTypography.measureSingleLine(chip.title, font: titleFont).width)
        let daysW = form.showsDays ? ceil(KeelTypography.measureSingleLine(chip.daysText, font: daysFont).width) + form.gap : 0
        let moveW = ceil(KeelTypography.measureSingleLine(chip.moveText, font: selectedMoveFont).width)
        return titleW + daysW + moveW + form.padding * 2 + form.gap
    }

    override public func layout() {
        super.layout()
        let rect = bounds
        wordsView.frame = rect
        guard rect.width > 0, rect.height > 0 else {
            chipFrames = []
            barFrame = .zero
            bar.isHidden = true
            lens.isHidden = true
            wordsView.needsDisplay = true
            return
        }

        let padX = CGFloat(OptionExpiryStripMetrics.edgePadding)
        let arrowGap = CGFloat(OptionExpiryStripMetrics.arrowGap)
        let cy = rect.height * 0.5
        let showArrows = showsPagingArrows
        let arrowW = CGFloat(strip.arrowSize)
        let hitSize = max(CGFloat(OptionExpiryStripMetrics.minimumHitSize), arrowW)

        var windowMinX = padX
        var windowMaxX = max(padX, rect.width - padX)

        if showArrows {
            let leadCenterX = padX + arrowW * 0.5
            let trailCenterX = rect.width - padX - arrowW * 0.5
            let leadRect = CGRect(
                x: leadCenterX - hitSize * 0.5,
                y: cy - hitSize * 0.5,
                width: hitSize,
                height: hitSize
            )
            let trailRect = CGRect(
                x: trailCenterX - hitSize * 0.5,
                y: cy - hitSize * 0.5,
                width: hitSize,
                height: hitSize
            )
            let buttonStyle: KeelIconButton.SizeStyle = arrowW >= CGFloat(OptionExpiryStripMetrics.mediumArrowSize)
                ? .regular24
                : .compact20
            let visualDiameter: CGFloat? = arrowW < hitSize ? arrowW : nil
            for (button, frame) in [(prevButton, leadRect), (nextButton, trailRect)] {
                if button.sizeStyle != buttonStyle { button.sizeStyle = buttonStyle }
                if button.visualDiameter != visualDiameter { button.visualDiameter = visualDiameter }
                if button.frame != frame { button.frame = frame }
            }
            windowMinX = padX + arrowW + arrowGap
            windowMaxX = max(windowMinX, rect.width - padX - arrowW - arrowGap)
        }

        let availableW = max(0, windowMaxX - windowMinX)
        let count = strip.chips.count
        guard count > 0, availableW > Self.barInset * 2 else {
            chipFrames = []
            barFrame = .zero
            bar.isHidden = true
            lens.isHidden = true
            wordsView.needsDisplay = true
            return
        }

        // All visible chips stay equally wide (`preferredChipWidth = 140` when room allows) with `padding 8` and `gap 5` (`A158`, `A159`).
        // Chip width never depends on `hasEarnings` so late-arriving earnings never shift chips (`chain-19`).
        let room = max(0, availableW - Self.barInset * 2)
        let standard = Self.standardForm
        let short = Self.compactForm

        func maxNeeded(in form: ChipForm) -> CGFloat {
            strip.chips.map { Self.chipWidth($0, in: form) }.max() ?? 0
        }

        let standardW = max(fullChipWidth ?? 0, maxNeeded(in: standard))
        let compactW = max(compactChipWidth ?? 0, maxNeeded(in: short))
        let chosenForm: ChipForm
        let equalChipW: CGFloat
        let maxPerChip = floor(room / CGFloat(count))
        if !strip.showsDays {
            chosenForm = short
            equalChipW = max(48, min(maxPerChip, max(compactW, Self.preferredChipWidth)))
        } else if standardW <= Self.preferredChipWidth, Self.preferredChipWidth <= maxPerChip {
            chosenForm = standard
            equalChipW = Self.preferredChipWidth
        } else if standardW <= maxPerChip {
            chosenForm = standard
            equalChipW = max(Self.preferredChipWidth <= maxPerChip ? Self.preferredChipWidth : 0, standardW)
        } else if count >= 2, compactW <= maxPerChip {
            chosenForm = short
            equalChipW = max(48, min(maxPerChip, max(compactW, Self.preferredChipWidth)))
        } else if standardW <= room {
            // Only reached if a caller supplies more chips than physically fit with days in `room`.
            chosenForm = standard
            equalChipW = max(Self.preferredChipWidth, standardW)
        } else {
            chosenForm = short
            equalChipW = max(48, min(Self.preferredChipWidth, maxPerChip))
        }
        chipForm = chosenForm

        let chipY = (rect.height - Self.chipHeight) * 0.5
        var frames: [(id: String, frame: CGRect, chip: OptionExpiryChip)] = []
        frames.reserveCapacity(count)

        let innerMaxX = windowMaxX - Self.barInset
        var cursorX = windowMinX + Self.barInset
        for chip in strip.chips {
            if cursorX + equalChipW > innerMaxX + 1 && !frames.isEmpty { break }
            let clampedW = min(equalChipW, max(48, innerMaxX - cursorX))
            frames.append((chip.id, CGRect(x: cursorX, y: chipY, width: clampedW, height: Self.chipHeight), chip))
            cursorX += clampedW
        }
        chipFrames = frames

        if let first = frames.first, let last = frames.last {
            barFrame = CGRect(
                x: first.frame.minX - Self.barInset,
                y: chipY,
                width: (last.frame.maxX - first.frame.minX) + Self.barInset * 2,
                height: Self.chipHeight
            )
            bar.isHidden = false
            if bar.frame != barFrame { bar.frame = barFrame }
        } else {
            barFrame = .zero
            bar.isHidden = true
        }
        syncLens(glide: false)
        wordsView.needsDisplay = true
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef {
            removeTrackingArea(trackingAreaRef)
        }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func accessibilityChildren() -> [Any]? {
        var children: [Any] = []
        if !prevButton.isHidden { children.append(prevButton) }
        for (id, frame, chip) in chipFrames {
            let words = [chip.title, chip.daysText, chip.moveText, chip.kindText, chip.help, chip.earningsHelp ?? ""].filter { !$0.isEmpty }
            children.append(PageAccessibilityElement.make(
                label: words.spokenList(), rect: frame, in: self, isSelected: chip.isSelected
            ) { [weak self] in self?.onSelectExpiry?(id) })
        }
        if !nextButton.isHidden { children.append(nextButton) }
        return children
    }

    override public func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? OptionExpiryStripView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    public func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        guard let kids = accessibilityChildren() else { return nil }
        for kid in kids.reversed() {
            if let el = kid as? NSAccessibilityElement, el.accessibilityFrame().contains(screenPoint) { return el }
        }
        return nil
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = chipFrames.first(where: { $0.frame.contains(pt) })
        if hit?.id != hoveredChipId {
            hoveredChipId = hit?.id
            wordsView.needsDisplay = true
        }
        guard let hit else { return toolTip = nil }
        let chip = hit.chip
        let showsBadge = drawsEarningsBadge(for: chip, in: hit.frame)
        if let earnings = chip.earningsHelp, showsBadge, badgeRect(in: hit.frame).contains(pt) {
            toolTip = earnings
        } else {
            let base = chip.kindText.isEmpty ? chip.help : "\(chip.kindText) \u{00B7} \(chip.help)"
            if let earnings = chip.earningsHelp, chip.hasEarnings, !showsBadge {
                toolTip = "\(base)\n\(earnings)"
            } else {
                toolTip = base
            }
        }
    }

    private func drawsEarningsBadge(for chip: OptionExpiryChip, in rect: CGRect) -> Bool {
        guard chip.hasEarnings else { return false }
        let titleW = ceil(KeelTypography.measureSingleLine(chip.title, font: Self.titleFont).width)
        let moveFont = chip.isSelected ? Self.selectedMoveFont : Self.moveFont
        let moveW = ceil(KeelTypography.measureSingleLine(chip.moveText, font: moveFont).width)
        return rect.width - chipForm.padding * 2 - badgeWidth - 5 - moveW - chipForm.gap >= titleW
    }

    override public func mouseExited(with event: NSEvent) {
        if hoveredChipId != nil {
            hoveredChipId = nil
            toolTip = nil
            wordsView.needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = chipFrames.first(where: { $0.frame.contains(pt) }) {
            pressedChipId = hit.id
            hoveredChipId = hit.id
            wordsView.needsDisplay = true
        } else {
            super.mouseDown(with: event)
        }
    }

    override public func mouseDragged(with event: NSEvent) {
        guard let pressedChipId else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let overPressed = chipFrames.first(where: { $0.id == pressedChipId })?.frame.contains(pt) == true
        let nextHover = overPressed ? pressedChipId : nil
        if nextHover != hoveredChipId {
            hoveredChipId = nextHover
            wordsView.needsDisplay = true
        }
    }

    override public func mouseUp(with event: NSEvent) {
        guard let pressed = pressedChipId else { return }
        pressedChipId = nil
        let pt = convert(event.locationInWindow, from: nil)
        let hit = chipFrames.first(where: { $0.frame.contains(pt) })
        hoveredChipId = hit?.id
        wordsView.needsDisplay = true
        if hit?.id == pressed, !isHiddenOrHasHiddenAncestor {
            onSelectExpiry?(pressed)
        }
    }

    private func refreshLiveChips(glide: Bool) {
        let liveChipsById = Dictionary(strip.chips.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        chipFrames = chipFrames.map { entry in
            (id: entry.id, frame: entry.frame, chip: liveChipsById[entry.id] ?? entry.chip)
        }
        syncLens(glide: glide)
        wordsView.needsDisplay = true
    }

    private func syncLens(glide shouldGlide: Bool) {
        guard let selected = chipFrames.first(where: { $0.chip.isSelected }),
              let first = chipFrames.first, let last = chipFrames.last,
              selected.frame.width > 0, selected.frame.height > Self.barInset * 2 else {
            lens.isHidden = true
            return
        }
        lens.isHidden = false
        let lensRect = selected.frame.insetBy(dx: 0, dy: Self.barInset)
        let place = KeelDropWay.Place(middle: lensRect.midX, width: lensRect.width)
        let rowChanged = abs(lastRowMetrics.y - lensRect.minY) > 0.25 || abs(lastRowMetrics.height - lensRect.height) > 0.25
        let canGlide = shouldGlide && !rowChanged && hasPlacedLens
            && !isHiddenOrHasHiddenAncestor && window != nil && !OffscreenRenderer.isRenderingOffscreen
        if canGlide {
            lens.glide(to: place, low: first.frame.minX, high: last.frame.maxX)
        } else {
            lastRowMetrics = (lensRect.minY, lensRect.height)
            lens.put(place, y: lensRect.minY, height: lensRect.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    private func drawWords() {
        guard !chipFrames.isEmpty else { return }

        // Hairlines between adjacent non-selected chips inside the one glass capsule (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
        if chipFrames.count > 1 {
            let lineH: CGFloat = 14
            let lineY = barFrame.midY - lineH * 0.5
            for idx in 0..<(chipFrames.count - 1) {
                if !chipFrames[idx].chip.isSelected && !chipFrames[idx + 1].chip.isSelected {
                    theme.glassDivider.setFill()
                    CGRect(x: chipFrames[idx].frame.maxX - 0.5, y: lineY, width: 1, height: lineH).fill()
                }
            }
        }

        let titleFont = Self.titleFont
        let daysFont = Self.daysFont

        for entry in chipFrames {
            let r = entry.frame
            let chip = entry.chip
            let pillRect = r.insetBy(dx: 0, dy: Self.barInset)
            let radius = pillRect.height * 0.5
            let isHovered = hoveredChipId == entry.id
            let isPressed = pressedChipId == entry.id && isHovered

            if !theme.isWindowInactive, isHovered || isPressed {
                let glow = theme.glassPointerOverlay(isPressed: isPressed, isPlain: bar.isPlain)
                KeelDrawing.fillRoundedRect(pillRect, radius: radius, color: glow)
            }
            if chip.isSelected, theme.increaseContrast, let edge = theme.controlEdge {
                KeelDrawing.strokeRoundedRect(pillRect, radius: radius, lineWidth: 1, color: edge)
            }

            let primaryInk = theme.glassInk
            let moveInk = theme.glassInk
            let secondaryInk = theme.glassSecondaryInk
            let moveFont = chip.isSelected ? Self.selectedMoveFont : Self.moveFont

            var leftX = r.minX + chipForm.padding
            var rightX = r.maxX - chipForm.padding

            if drawsEarningsBadge(for: chip, in: r) {
                let badgeRect = badgeRect(in: r)
                OptionsLook.drawTag(earningsBadgeText, in: badgeRect, fill: theme.warningSoft, ink: theme.warning)
                rightX = badgeRect.minX - 5
            }

            let moveW = ceil(KeelTypography.measureSingleLine(chip.moveText, font: moveFont).width)
            let moveRect = CGRect(x: max(leftX, rightX - moveW), y: r.minY, width: moveW, height: r.height)
            KeelTypography.drawSingleLine(
                chip.moveText,
                in: moveRect,
                font: moveFont,
                color: moveInk,
                alignment: .right
            )
            rightX = moveRect.minX - chipForm.gap

            let titleW = min(max(0, rightX - leftX), ceil(KeelTypography.measureSingleLine(chip.title, font: titleFont).width))
            let titleRect = CGRect(x: leftX, y: r.minY, width: titleW, height: r.height)
            KeelTypography.drawSingleLine(
                chip.title,
                in: titleRect,
                font: titleFont,
                color: primaryInk,
                alignment: .left
            )
            leftX += titleW + chipForm.gap

            // Beside the mark of the earnings the days can be too much: then this chip alone goes without them.
            let daysW = ceil(KeelTypography.measureSingleLine(chip.daysText, font: daysFont).width)
            if chipForm.showsDays, rightX - leftX >= daysW {
                let daysRect = CGRect(x: leftX, y: r.minY, width: daysW, height: r.height)
                KeelTypography.drawSingleLine(
                    chip.daysText,
                    in: daysRect,
                    font: daysFont,
                    color: secondaryInk,
                    alignment: .left
                )
            }
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Capsule bar, grey lens, and chip labels draw via `bar`, `lens`, and `wordsView`.
    }
}

@MainActor
private final class ExpiryStripPaintView: KeelFlippedView {
    var onDraw: ((CGRect) -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        onDraw?(bounds)
    }
}
