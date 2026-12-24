import AppKit
import KeelCore
import KeelUI

/// The month of the replay bar (`PLAN.md` A04 and A42, `timeline.html` overlay, `trade-replay-calendar-dark.png`).
///
/// `272 pt` wide, Monday to Friday. A dot marks a day with trades, and its help says how many; `½` stands on a half day,
/// days to come are dimmed. A click enters that day and closes the calendar.
@MainActor
public final class ReplayCalendarPopover: KeelFlippedView, KeelThemeable {
    public static let bodyWidth: CGFloat = 272

    public var viewModel: ReplayCalendarMonthViewModel {
        didSet {
            monthView.viewModel = viewModel
            nextMonthButton.isEnabled = viewModel.canAdvanceToNextMonth
            headerLabel.text = viewModel.title
            needsLayout = true
        }
    }

    public var localizer: Localizer {
        didSet {
            applyTexts()
            needsLayout = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            popoverView.theme = theme
            monthView.theme = theme
            previousMonthButton.theme = theme
            nextMonthButton.theme = theme
            headerLabel.color = theme.glassInk
            applySymbols()
            needsDisplay = true
        }
    }

    public var onPickDay: ((_ dayOffset: Int) -> Void)? {
        didSet { monthView.onPickDay = onPickDay }
    }

    public var onStepMonth: ((_ delta: Int) -> Void)?

    /// A click outside. Escape is answered by the store, which closes one layer at a time.
    public var onClose: (() -> Void)?

    let popoverView: PagePopoverCard
    public let previousMonthButton: KeelIconButton
    public let nextMonthButton: KeelIconButton
    let headerLabel: PageLabelView
    let monthView: ReplayCalendarMonthView
    private let contentView = KeelFlippedView()

    public init(
        viewModel: ReplayCalendarMonthViewModel,
        localizer: Localizer = .english,
        theme: KeelTheme = .default
    ) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.monthView = ReplayCalendarMonthView(viewModel: viewModel, localizer: localizer, theme: theme)
        self.headerLabel = PageLabelView(
            text: viewModel.title,
            font: KeelTypography.systemFont(ofSize: 13, weight: .bold),
            color: theme.glassInk,
            alignment: .center
        )
        self.previousMonthButton = KeelIconButton(
            symbolName: "chevron.left",
            accessibilityTitle: localizer.string("replayCalendar.previousMonth"),
            sizeStyle: .compact20,
            theme: theme
        )
        self.nextMonthButton = KeelIconButton(
            symbolName: "chevron.right",
            accessibilityTitle: localizer.string("replayCalendar.nextMonth"),
            sizeStyle: .compact20,
            isEnabled: viewModel.canAdvanceToNextMonth,
            theme: theme
        )
        self.popoverView = PagePopoverCard(theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        contentView.addSubview(previousMonthButton)
        contentView.addSubview(headerLabel)
        contentView.addSubview(nextMonthButton)
        contentView.addSubview(monthView)
        popoverView.addSubview(contentView)
        addSubview(popoverView)
        popoverView.onCancel = { [weak self] in self?.onClose?() }
        previousMonthButton.onAction = { [weak self] in self?.onStepMonth?(-1) }
        nextMonthButton.onAction = { [weak self] in self?.onStepMonth?(1) }
        applyTexts()
        applySymbols()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func applyTexts() {
        monthView.localizer = localizer
        previousMonthButton.accessibilityTitle = localizer.string("replayCalendar.previousMonth")
        previousMonthButton.toolTip = previousMonthButton.accessibilityTitle
        nextMonthButton.accessibilityTitle = localizer.string("replayCalendar.nextMonth")
        nextMonthButton.toolTip = nextMonthButton.accessibilityTitle
        popoverView.setAccessibilityLabel(localizer.string("replayCalendar.title"))
    }

    private func applySymbols() {
        let isMirrored = theme.layoutDirection == .rightToLeft
        previousMonthButton.symbolName = isMirrored ? "chevron.right" : "chevron.left"
        nextMonthButton.symbolName = isMirrored ? "chevron.left" : "chevron.right"
    }

    /// Size of the card for the weeks on show.
    public var preferredBodySize: CGSize {
        CGSize(width: Self.bodyWidth, height: 20 + 30 + monthView.preferredHeight(forWidth: Self.bodyWidth - 20))
    }

    /// Places the card at `anchor` (the date button) inside `containerBounds`, above it when there is no room below.
    @discardableResult
    public func place(at anchor: CGRect, within containerBounds: CGRect) -> KeelPlacedGeometry {
        frame = containerBounds
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: preferredBodySize,
            preferredSide: .bottom,
            alignment: .start,
            gap: 6,
            bounds: containerBounds.insetBy(dx: 8, dy: 8)
        )
        popoverView.frame = placed.frame
        contentView.frame = popoverView.bounds.insetBy(dx: 10, dy: 10)
        layoutContent()
        return placed
    }

    override public func layout() {
        super.layout()
        layoutContent()
    }

    private func layoutContent() {
        let width = Self.bodyWidth - 20
        let isMirrored = theme.layoutDirection == .rightToLeft
        previousMonthButton.frame = CGRect(x: isMirrored ? width - 20 : 0, y: 3, width: 20, height: 20)
        nextMonthButton.frame = CGRect(x: isMirrored ? 0 : width - 20, y: 3, width: 20, height: 20)
        headerLabel.frame = CGRect(x: 26, y: 0, width: width - 52, height: 26)
        monthView.frame = CGRect(x: 0, y: 30, width: width, height: monthView.preferredHeight(forWidth: width))
    }

    override public func mouseDown(with event: NSEvent) {
        if !popoverView.frame.contains(convert(event.locationInWindow, from: nil)) {
            onClose?()
        }
    }
}

/// The weekday heads, the day cells and the note about half days of `ReplayCalendarPopover`.
@MainActor
final class ReplayCalendarMonthView: KeelFlippedView, KeelThemeable {
    static let cellHeight: CGFloat = 30
    static let gap: CGFloat = 4
    private static let headHeight: CGFloat = 16
    private static let legendLineHeight: CGFloat = 14

    var viewModel: ReplayCalendarMonthViewModel {
        didSet { needsDisplay = true }
    }

    var localizer: Localizer {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onPickDay: ((Int) -> Void)?

    private var hoveredDayOffset: Int?
    private var trackingAreaRef: NSTrackingArea?

    init(viewModel: ReplayCalendarMonthViewModel, localizer: Localizer, theme: KeelTheme) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.grid)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        if markedDay == nil {
            let days = viewModel.weeks.joined().filter(\.isSelectable)
            hoveredDayOffset = (days.first(where: \.isCurrentReplayDay) ?? days.last)?.dayOffset
            needsDisplay = true
        }
        return super.becomeFirstResponder()
    }

    /// Left and Right go to the day before and after, Up and Down to the week before and after; Return replays the marked day.
    override func keyDown(with event: NSEvent) {
        let isMirrored = theme.layoutDirection == .rightToLeft
        switch event.keyCode {
        case 123: moveMark(by: isMirrored ? 1 : -1)
        case 124: moveMark(by: isMirrored ? -1 : 1)
        case 125: moveMark(by: 5)
        case 126: moveMark(by: -5)
        case 36, 49, 76: if let markedDay { pick(dayOffset: markedDay.dayOffset) }
        default: super.keyDown(with: event)
        }
    }

    /// The day that the pointer or the keys are at.
    private var markedDay: ReplayCalendarDayViewModel? {
        viewModel.weeks.joined().first { $0.dayOffset == hoveredDayOffset && $0.isSelectable }
    }

    /// Goes on in the same direction over days that cannot be replayed, and stays where it is when none is left.
    private func moveMark(by step: Int) {
        let days = Array(viewModel.weeks.joined())
        guard let start = days.firstIndex(where: { $0.dayOffset == hoveredDayOffset }) else {
            hoveredDayOffset = days.last(where: \.isSelectable)?.dayOffset
            needsDisplay = true
            return
        }
        var index = start + step
        while days.indices.contains(index), !days[index].isSelectable { index += step }
        guard days.indices.contains(index) else { return }
        hoveredDayOffset = days[index].dayOffset
        needsDisplay = true
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        Self.headHeight + Self.gap + CGFloat(viewModel.weeks.count) * (Self.cellHeight + Self.gap) + legendHeight(forWidth: width)
    }

    /// The note about half days, in a month that has one.
    private func legendHeight(forWidth width: CGFloat) -> CGFloat {
        guard hasHalfDay else { return 0 }
        let isLong = KeelTypography.measureSingleLine(localizer.string("replayCalendar.legend"), font: KeelTypography.font(.subheadline)).width > width
        return Self.legendLineHeight * (isLong ? 2 : 1)
    }

    private var hasHalfDay: Bool { viewModel.weeks.joined().contains { $0.cell.isHalfDay } }

    private var columnWidth: CGFloat {
        (bounds.width - Self.gap * 4) / 5
    }

    private func columnX(_ column: Int) -> CGFloat {
        let visual = theme.layoutDirection == .rightToLeft ? (4 - column) : column
        return CGFloat(visual) * (columnWidth + Self.gap)
    }

    /// Frame of the cell of `dayOffset`, for tests and for the pointer.
    func cellFrame(forDayOffset dayOffset: Int) -> CGRect? {
        for (row, week) in viewModel.weeks.enumerated() {
            if let column = week.firstIndex(where: { $0.dayOffset == dayOffset }) {
                return CGRect(
                    x: columnX(column),
                    y: Self.headHeight + Self.gap + CGFloat(row) * (Self.cellHeight + Self.gap),
                    width: columnWidth,
                    height: Self.cellHeight
                )
            }
        }
        return nil
    }

    private func day(at point: CGPoint) -> ReplayCalendarDayViewModel? {
        for week in viewModel.weeks {
            for day in week {
                if let rect = cellFrame(forDayOffset: day.dayOffset), rect.contains(point) {
                    return day
                }
            }
        }
        return nil
    }

    /// Enters the day of `dayOffset` when it can be replayed.
    @discardableResult
    func pick(dayOffset: Int) -> Bool {
        guard let day = viewModel.weeks.joined().first(where: { $0.dayOffset == dayOffset }),
              day.isSelectable else {
            return false
        }
        onPickDay?(dayOffset)
        return true
    }

    // MARK: - Pointer

    override func updateTrackingAreas() {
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

    override func mouseMoved(with event: NSEvent) {
        let day = day(at: convert(event.locationInWindow, from: nil))
        guard day?.dayOffset != hoveredDayOffset else { return }
        hoveredDayOffset = day?.dayOffset
        toolTip = day?.tooltip
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        hoveredDayOffset = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        if let day = day(at: convert(event.locationInWindow, from: nil)) {
            pick(dayOffset: day.dayOffset)
        }
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        let smallFont = KeelTypography.font(.subheadline)
        for (column, title) in viewModel.weekdayHeaders.prefix(5).enumerated() {
            KeelTypography.drawSingleLine(
                title,
                in: CGRect(x: columnX(column), y: 0, width: columnWidth, height: Self.headHeight),
                font: smallFont,
                color: theme.glassLabel,
                alignment: .center
            )
        }

        for week in viewModel.weeks {
            for day in week {
                if let rect = cellFrame(forDayOffset: day.dayOffset) {
                    drawCell(day, in: rect)
                }
            }
        }

        guard hasHalfDay else { return }
        let legend = localizer.string("replayCalendar.legend")
        let legendAlignment: NSTextAlignment = theme.layoutDirection == .rightToLeft ? .right : .left
        let legendHeight = legendHeight(forWidth: bounds.width)
        let legendRect = CGRect(x: 0, y: bounds.height - legendHeight, width: bounds.width, height: legendHeight)
        if legendRect.height > Self.legendLineHeight {
            KeelTypography.drawWrapped(
                legend,
                in: legendRect,
                style: .subheadline,
                color: theme.glassLabel,
                alignment: legendAlignment
            )
        } else {
            KeelTypography.drawSingleLine(
                legend,
                in: legendRect,
                font: smallFont,
                color: theme.glassLabel,
                alignment: legendAlignment
            )
        }
    }

    private func drawCell(_ day: ReplayCalendarDayViewModel, in rect: CGRect) {
        let cell = day.cell
        let isHoliday = cell.holidayName != nil || !cell.isTradingDay
        // Days to come step back, with their sign for a half day.
        let alpha: CGFloat = !cell.isInDisplayedMonth ? 0.45 : cell.isFuture ? 0.55 : 1

        if hoveredDayOffset == day.dayOffset, day.isSelectable { KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.hoverOverlay) }
        if day.isCurrentReplayDay {
            KeelDrawing.strokeRoundedRect(rect, radius: 6, lineWidth: 2, color: theme.glassInk)
        } else if day.isToday {
            KeelDrawing.strokeRoundedRect(rect, radius: 6, lineWidth: 2, color: theme.tint)
        }

        let ink = isHoliday || cell.isFuture ? theme.faint : theme.glassInk
        let color = ink.withAlphaComponent(ink.alphaComponent * alpha)
        let font = KeelTypography.systemFont(ofSize: 12, weight: day.isCurrentReplayDay ? .semibold : .regular)
        let number = "\(cell.dayOfMonth)"
        let half = "\u{00BD}"
        let halfFont = KeelTypography.font(.footnote)
        let numberWidth = KeelTypography.measureSingleLine(number, font: font).width
        let halfWidth = cell.isHalfDay ? KeelTypography.measureSingleLine(half, font: halfFont).width : 0
        // The number and the sign for a half day stand in the middle together.
        let left = rect.midX - (numberWidth + (cell.isHalfDay ? 2 + halfWidth : 0)) / 2
        KeelTypography.drawSingleLine(
            number, in: CGRect(x: left, y: rect.minY + 7, width: numberWidth, height: 16), font: font, color: color, alignment: .left
        )
        if cell.isHalfDay {
            KeelTypography.drawSingleLine(
                half, in: CGRect(x: left + numberWidth + 2, y: rect.minY + 6, width: halfWidth, height: 12), font: halfFont,
                color: theme.glassLabel.withAlphaComponent(alpha), alignment: .left
            )
        }
        if day.tradeCount > 0 {
            theme.accent.withAlphaComponent(alpha).setFill()
            NSBezierPath(ovalIn: CGRect(x: rect.midX - 2, y: rect.maxY - 7, width: 4, height: 4)).fill()
        }
    }
}
