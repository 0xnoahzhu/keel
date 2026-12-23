import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Horizontal expiration chip bar with `←` / `→` window paging, DTE, `±$` expected move, and earnings badge (`PLAN.md` A07, `options.html` `.op-chips`).
@MainActor
public final class OptionExpiryStripView: KeelFlippedView, KeelThemeable {
    public static let stripHeight: CGFloat = 34
    public static let chipHeight: CGFloat = 24
    public static let minimumChipWidth: CGFloat = 126
    public static let chipSpacing: CGFloat = 6

    public var strip: OptionExpiryStrip {
        didSet {
            syncArrowButtons()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var earningsBadgeText: String {
        didSet { needsDisplay = true }
    }

    public var earlierExpiriesHelp: String {
        didSet { prevButton.toolTip = earlierExpiriesHelp }
    }

    public var laterExpiriesHelp: String {
        didSet { nextButton.toolTip = laterExpiriesHelp }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            prevButton.theme = theme
            nextButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onSelectExpiry: ((String) -> Void)?
    public var onScrollExpiries: ((Int) -> Void)?

    public let prevButton: KeelIconButton
    public let nextButton: KeelIconButton

    private struct ChipForm {
        let padding: CGFloat
        let gap: CGFloat
        let showsDays: Bool
    }

    private var chipForm = ChipForm(padding: 8, gap: 5, showsDays: true)
    private var chipFrames: [(id: String, frame: CGRect, chip: OptionExpiryChip)] = []
    private var hoveredChipId: String?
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
            sizeStyle: .compact20,
            isEnabled: strip.canGoBack,
            theme: theme
        )
        self.nextButton = KeelIconButton(
            symbolName: "chevron.right",
            accessibilityTitle: laterExpiriesHelp,
            sizeStyle: .compact20,
            isEnabled: strip.canGoOn,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection

        prevButton.toolTip = earlierExpiriesHelp
        nextButton.toolTip = laterExpiriesHelp
        prevButton.onAction = { [weak self] in
            self?.onScrollExpiries?(-1)
        }
        nextButton.onAction = { [weak self] in
            self?.onScrollExpiries?(1)
        }

        addSubview(prevButton)
        addSubview(nextButton)
        syncArrowButtons()

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: Self.stripHeight)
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

    override public func layout() {
        super.layout()
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else {
            chipFrames = []
            return
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let padX: CGFloat = 12
        let cy = rect.height * 0.5
        let showArrows = showsPagingArrows
        let arrowW: CGFloat = 20

        var windowMinX = padX
        var windowMaxX = max(padX, rect.width - padX)

        if showArrows {
            let leadRect = CGRect(
                x: isRTL ? (rect.width - padX - arrowW) : padX,
                y: cy - arrowW * 0.5,
                width: arrowW,
                height: arrowW
            )
            let trailRect = CGRect(
                x: isRTL ? padX : (rect.width - padX - arrowW),
                y: cy - arrowW * 0.5,
                width: arrowW,
                height: arrowW
            )
            prevButton.frame = leadRect
            nextButton.frame = trailRect
            windowMinX = padX + arrowW + 6
            windowMaxX = max(windowMinX, rect.width - padX - arrowW - 6)
        }

        let availableW = max(0, windowMaxX - windowMinX)
        let count = strip.chips.count
        guard count > 0, availableW > 0 else {
            chipFrames = []
            return
        }

        let titleFont = KeelTypography.systemFont(ofSize: 12, weight: .bold, tabularDigits: true)
        let subFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let badgeFont = KeelTypography.systemFont(ofSize: 10.5, weight: .semibold, tabularDigits: false)

        /// The words of a chip without its padding and gaps, with or without the days that are left.
        func wordsWidth(_ chip: OptionExpiryChip, withDays: Bool) -> CGFloat {
            let titleW = KeelTypography.measureSingleLine(chip.title, font: titleFont).width
            let daysW = withDays ? KeelTypography.measureSingleLine(chip.daysText, font: subFont).width : 0
            let moveW = KeelTypography.measureSingleLine(chip.moveText, font: subFont).width
            let earnW: CGFloat = chip.hasEarnings
                ? (max(15, KeelTypography.measureSingleLine(earningsBadgeText, font: badgeFont).width + 8) + 5)
                : 0
            return titleW + daysW + moveW + earnW
        }

        // Names in other languages are longer: first the gaps get smaller, then the days go to the help text.
        let room = availableW - Self.chipSpacing * CGFloat(max(0, count - 1))
        let forms = [ChipForm(padding: 8, gap: 5, showsDays: true), ChipForm(padding: 5, gap: 4, showsDays: true)]
        chipForm = forms.first { form in
            strip.chips.map { wordsWidth($0, withDays: true) + 2 * form.padding + 2 * form.gap }.reduce(0, +) <= room
        } ?? ChipForm(padding: 8, gap: 5, showsDays: false)
        let neededWidths = strip.chips.map {
            ceil(wordsWidth($0, withDays: chipForm.showsDays) + 2 * chipForm.padding + (chipForm.showsDays ? 2 : 1) * chipForm.gap)
        }
        var desiredWidths = neededWidths.map { max(Self.minimumChipWidth, $0) }
        let excess = desiredWidths.reduce(0, +) - room
        if excess > 0 {
            // The smallest width is only for the look: it gives way before a word is cut off.
            let slack = zip(desiredWidths, neededWidths).map { $0 - $1 }
            let share = min(1, excess / max(1, slack.reduce(0, +)))
            desiredWidths = zip(desiredWidths, slack).map { $0 - ceil($1 * share) }
        }

        let chipY = (rect.height - Self.chipHeight) * 0.5
        var frames: [(id: String, frame: CGRect, chip: OptionExpiryChip)] = []
        frames.reserveCapacity(count)

        if isRTL {
            var cursorX = windowMaxX
            for (idx, chip) in strip.chips.enumerated() {
                let w = desiredWidths[idx]
                cursorX -= w
                if cursorX < windowMinX - 1 { break }
                frames.append((chip.id, CGRect(x: cursorX, y: chipY, width: w, height: Self.chipHeight), chip))
                cursorX -= Self.chipSpacing
            }
        } else {
            var cursorX = windowMinX
            for (idx, chip) in strip.chips.enumerated() {
                let w = desiredWidths[idx]
                if cursorX + w > windowMaxX + 1 && !frames.isEmpty { break }
                let clampedW = min(w, max(48, windowMaxX - cursorX))
                frames.append((chip.id, CGRect(x: cursorX, y: chipY, width: clampedW, height: Self.chipHeight), chip))
                cursorX += clampedW + Self.chipSpacing
            }
        }
        chipFrames = frames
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
        let chips = chipFrames.map { id, frame, chip in
            let words = [chip.title, chip.daysText, chip.moveText, chip.kindText, chip.help].filter { !$0.isEmpty }
            return PageAccessibilityElement.make(
                label: words.joined(separator: ", "), rect: frame, in: self, isSelected: chip.isSelected
            ) { [weak self] in self?.onSelectExpiry?(id) }
        }
        return (super.accessibilityChildren() ?? []) + chips
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hit = chipFrames.first(where: { $0.frame.contains(pt) })
        if hit?.id != hoveredChipId {
            hoveredChipId = hit?.id
            if let chip = hit?.chip {
                toolTip = chip.kindText.isEmpty ? chip.help : "\(chip.kindText) \u{00B7} \(chip.help)"
            } else {
                toolTip = nil
            }
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if hoveredChipId != nil {
            hoveredChipId = nil
            toolTip = nil
            needsDisplay = true
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let hit = chipFrames.first(where: { $0.frame.contains(pt) }) {
            onSelectExpiry?(hit.id)
        } else {
            super.mouseDown(with: event)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let titleFont = KeelTypography.systemFont(ofSize: 12, weight: .bold, tabularDigits: true)
        let subFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
        let badgeFont = KeelTypography.systemFont(ofSize: 10.5, weight: .semibold, tabularDigits: false)

        for entry in chipFrames {
            let chip = entry.chip
            let r = entry.frame
            let radius = r.height * 0.5

            let fill: NSColor
            let border: NSColor
            if chip.isSelected {
                fill = theme.selectionSoft
                border = theme.accent.withAlphaComponent(0.55)
            } else if hoveredChipId == chip.id {
                fill = theme.controlFill
                border = theme.line
            } else {
                fill = theme.controlSubtleFill
                border = theme.line
            }

            KeelDrawing.fillRoundedRect(r, radius: radius, color: fill)
            KeelDrawing.strokeRoundedRect(r, radius: radius, lineWidth: 1.0, color: border)

            var leftX = r.minX + chipForm.padding
            var rightX = r.maxX - chipForm.padding

            if chip.hasEarnings {
                let bw = max(15, KeelTypography.measureSingleLine(earningsBadgeText, font: badgeFont).width + 8)
                let bh: CGFloat = 15
                let badgeRect = CGRect(x: rightX - bw, y: r.midY - bh * 0.5, width: bw, height: bh)
                KeelDrawing.fillRoundedRect(badgeRect, radius: 4, color: theme.warningSoft)
                KeelTypography.drawSingleLine(
                    earningsBadgeText,
                    in: badgeRect,
                    font: badgeFont,
                    color: theme.warning,
                    alignment: .center
                )
                rightX = badgeRect.minX - 5
            }

            let moveW = KeelTypography.measureSingleLine(chip.moveText, font: subFont).width
            let moveRect = CGRect(x: max(leftX, rightX - moveW), y: r.minY, width: moveW, height: r.height)
            KeelTypography.drawSingleLine(
                chip.moveText,
                in: moveRect,
                font: subFont,
                color: theme.text,
                alignment: .right
            )
            rightX = moveRect.minX - chipForm.gap

            let titleW = min(max(0, rightX - leftX), KeelTypography.measureSingleLine(chip.title, font: titleFont).width)
            let titleRect = CGRect(x: leftX, y: r.minY, width: titleW, height: r.height)
            KeelTypography.drawSingleLine(
                chip.title,
                in: titleRect,
                font: titleFont,
                color: theme.text,
                alignment: .left
            )
            leftX += titleW + chipForm.gap

            if chipForm.showsDays, rightX > leftX + 6 {
                let daysRect = CGRect(x: leftX, y: r.minY, width: rightX - leftX, height: r.height)
                KeelTypography.drawSingleLine(
                    chip.daysText,
                    in: daysRect,
                    font: subFont,
                    color: theme.muted,
                    alignment: .left
                )
            }
        }
    }
}
