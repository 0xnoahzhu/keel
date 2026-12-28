import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Collapsible (`⇧⌘R`) 24-hour Day Replay bar of the `Trade` page (`PLAN.md` A04, `timeline.html`, `trade-replay-dark.png`).
///
/// One `40 pt` row: day before, date (opens the P&L calendar), day after, the track of the trade date with its session
/// bands, P&L curve, event marks and playhead, the moment, the day's P&L, play, `1× / 10× / 60×`, `Live` or
/// `Back to Today`, and the chevron that hides Book, News, Facts and Activity (`⇧⌘Y`). Collapsed it keeps a `28 pt` row
/// with the date, the day's P&L, the number of events and `Live` / `Back to Today`; a click on its empty part opens it.
@MainActor
public final class ReplayTimelineBarView: KeelGroundView, KeelThemeable {
    public static let calendarPopoverId = "timeline.calendar"
    public static let expandedHeight: CGFloat = 42
    public static let collapsedHeight: CGFloat = 30
    static let eventMenuPopoverId = "timeline.event"
    static let trackHeight: CGFloat = 28
    static let smallestTrack: CGFloat = 44
    private static let iconButtonSize: CGFloat = KeelControlSize.small.height

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet {
            applyThemeToControls()
            needsLayout = true
            needsDisplay = true
        }
    }

    public private(set) var viewModel: ReplayTimelineViewModel

    public let previousDayButton: KeelIconButton
    public let dateButton: KeelButton
    public let nextDayButton: KeelIconButton
    public let trackView: ReplayTrackView
    public let playButton: KeelIconButton
    public let speedSegments: KeelSegmentedControl
    public let speedButton: KeelButton
    public let detailsButton: KeelIconButton
    public let calendarPopover: ReplayCalendarPopover

    private let dateLabel = PageLabelView(alignment: .center)
    private let timeLabel = PageLabelView()
    private let pnlLabel = PageLabelView()
    /// The name of the figure, where the row has room for it.
    let pnlNameLabel = PageLabelView()
    private let eventsLabel = PageLabelView()
    private let liveTag: ReplayLiveTagView
    /// There is a price that can be live or frozen, or no connection.
    private var saysLive = true
    private let eventMenu: PageMenuOverlayView
    private var builtTrackWidth: CGFloat
    private var observerToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let initialTrackWidth: CGFloat = 548
        let initial = store.replayTimelineViewModel(
            trackWidth: Double(initialTrackWidth),
            trackHeight: Double(Self.trackHeight)
        )
        let loc = store.localizer
        self.viewModel = initial
        self.builtTrackWidth = initialTrackWidth
        self.previousDayButton = KeelIconButton(symbolName: "chevron.left", accessibilityTitle: "", sizeStyle: .regular24, theme: theme)
        self.dateButton = KeelButton(title: "", role: .plain, size: .small, theme: theme)
        self.nextDayButton = KeelIconButton(symbolName: "chevron.right", accessibilityTitle: "", sizeStyle: .regular24, theme: theme)
        self.trackView = ReplayTrackView(viewModel: initial, localizer: loc, theme: theme)
        self.playButton = KeelIconButton(symbolName: "play.fill", accessibilityTitle: "", sizeStyle: .regular24, theme: theme)
        self.speedSegments = KeelSegmentedControl(segments: [], size: .small, fitsTitles: true, theme: theme)
        self.speedSegments.titleSize = KeelControlSize.mini.fontSize
        self.speedButton = KeelButton(title: "", role: .plain, size: .small, theme: theme)
        self.detailsButton = KeelIconButton(symbolName: "chevron.down", accessibilityTitle: "", sizeStyle: .regular24, theme: theme)
        self.liveTag = ReplayLiveTagView(theme: theme)
        self.calendarPopover = ReplayCalendarPopover(
            viewModel: store.replayEngine.calendarViewModel(localizer: loc),
            localizer: loc,
            theme: theme
        )
        self.eventMenu = PageMenuOverlayView(theme: theme)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        dateLabel.fontSource = { KeelTypography.systemFont(ofSize: KeelControlSize.small.fontSize, weight: .semibold) }
        dateLabel.setAccessibilityElement(false)
        // On top of its button, whose hover and press colors would cover it otherwise.
        dateLabel.letsClicksThrough = true
        pnlLabel.fontSource = { KeelTypography.figures(.body) }
        for view in [
            previousDayButton, dateButton, dateLabel, nextDayButton, trackView, timeLabel, pnlNameLabel, pnlLabel, eventsLabel,
            playButton, speedSegments, speedButton, liveTag, detailsButton
        ] as [NSView] {
            addSubview(view)
        }
        wireActions()
        applyThemeToControls()
        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store, !store.isLocked else { return false }
            return store.navigation.page == .trade
                && store.navigation.tradeSubView == .chart
                && store.navigation.tradeDisplayMode == .list
        }) { [weak self] in
            self?.syncFromStore()
        }
        syncFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: store.replayEngine.isCollapsed ? Self.collapsedHeight : Self.expandedHeight)
    }

    // MARK: - Actions

    private func wireActions() {
        previousDayButton.onAction = { [weak self] in _ = self?.store.stepReplayDay(-1) }
        nextDayButton.onAction = { [weak self] in _ = self?.store.stepReplayDay(1) }
        dateButton.onAction = { [weak self] in self?.toggleCalendar() }
        playButton.onAction = { [weak self] in self?.store.toggleReplayPlayback() }
        speedSegments.onSelect = { [weak self] id in
            if let raw = Int(id), let speed = ReplaySpeed(rawValue: raw) {
                self?.store.setReplaySpeed(speed)
            }
        }
        speedButton.onAction = { [weak self] in
            guard let self else { return }
            self.store.setReplaySpeed(self.viewModel.speed.nextSpeed)
        }
        detailsButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in await self.store.toggleTradeDetails() }
        }

        trackView.markText = { [weak self] mark in self?.store.replayMarkText(mark) ?? ("", "") }
        trackView.trackText = { [weak self] minute in
            guard let self else { return "" }
            return self.store.replayTrackText(atMinute: minute, in: self.viewModel)
        }
        pnlNameLabel.setAccessibilityElement(false)
        trackView.onMoveToMinute = { [weak self] minute in self?.moveToMinute(minute) }
        trackView.onSelectEvent = { [weak self] pin in
            guard let self else { return }
            self.store.setSelection(.timelineEvent(id: pin.event.id))
            self.moveToMinute(pin.relativeMinuteET)
        }
        trackView.onEventMenu = { [weak self] pin, point in self?.openEventMenu(for: pin, at: point) }

        calendarPopover.onPickDay = { [weak self] offset in
            guard let self else { return }
            self.enterDay(offset)
            // The arrow keys go on in the day that was chosen.
            self.trackView.takeKeyboard()
        }
        calendarPopover.onStepMonth = { [weak self] delta in
            guard let self else { return }
            self.store.replayEngine.stepCalendarMonth(delta)
            self.syncFromStore()
        }
        calendarPopover.onClose = { [weak self] in self?.store.closePopover() }

        eventMenu.onDismiss = { [weak self] in self?.store.closePopover() }
        eventMenu.onSelect = { [weak self] itemId in self?.runEventMenuItem(itemId) }
    }

    /// Opens the calendar at the date button, or closes it.
    public func toggleCalendar() {
        if store.overlays.popover?.id == Self.calendarPopoverId {
            store.closePopover()
        } else {
            store.togglePopover(Self.calendarPopoverId, anchor: PageOverlaySupport.anchor(for: dateButton.bounds, of: dateButton))
        }
    }

    /// Enters a day chosen in the calendar at the minute on show; today goes back to live.
    public func enterDay(_ dayOffset: Int) {
        if dayOffset == 0 {
            _ = store.returnToLive()
        } else {
            _ = store.enterReplay(dayOffset: dayOffset, relativeMinuteET: viewModel.moment.relativeMinuteET)
        }
        store.closePopover()
    }

    /// Moves the playhead inside the day on show; today, a minute at or after now is live.
    public func moveToMinute(_ minute: Int) {
        let axis = viewModel.axis
        _ = store.enterReplay(
            dayOffset: viewModel.moment.tradeDayOffset,
            relativeMinuteET: min(axis.endMinute, max(axis.startMinute, minute))
        )
    }

    private func openEventMenu(for pin: ReplayTimelineEventPin, at point: CGPoint) {
        store.setSelection(.timelineEvent(id: pin.event.id))
        store.togglePopover(
            Self.eventMenuPopoverId,
            anchor: PageOverlaySupport.anchor(for: CGRect(x: point.x, y: point.y, width: 1, height: 1), of: trackView),
            argument: pin.event.id
        )
    }

    private var pinUnderMenu: ReplayTimelineEventPin? {
        guard let popover = store.overlays.popover, popover.id == Self.eventMenuPopoverId else { return nil }
        return viewModel.eventPins.first { $0.event.id == popover.argument }
    }

    func eventMenuRows() -> [KeelMenuView.Row] {
        guard let pin = pinUnderMenu else { return [] }
        let loc = store.localizer
        var rows: [KeelMenuView.Row] = [
            .item(.init(id: "replay", title: loc.string("replayBar.replayThisMoment")))
        ]
        if let symbol = pin.event.symbol {
            rows.append(.item(.init(id: "chart", title: loc.format("replayBar.showChart", symbol))))
        }
        return rows
    }

    func runEventMenuItem(_ itemId: String) {
        guard let pin = pinUnderMenu else { return }
        store.closePopover()
        switch itemId {
        case "replay":
            moveToMinute(pin.relativeMinuteET)
        case "chart":
            guard let symbol = pin.event.symbol else { return }
            Task { @MainActor [weak self] in
                await self?.store.selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            }
        default:
            break
        }
    }

    // MARK: - Store

    private var lastSyncedLanguage: SupportedLanguage?
    private var lastSyncedClock: ShownClock?

    public func syncFromStore() {
        let isShown = store.navigation.page == .trade
            && store.navigation.tradeSubView == .chart
            && store.navigation.tradeDisplayMode == .list
        let popoverId = store.overlays.popover?.id
        store.setReplayBarVisible(
            isShown && !store.isLocked,
            showsTrack: !store.replayEngine.isCollapsed
        )
        let ownsPopover = popoverId == Self.calendarPopoverId || popoverId == Self.eventMenuPopoverId
        guard isShown || ownsPopover || calendarPopover.superview != nil || eventMenu.superview != nil else { return }

        let prevVM = viewModel
        let prevSaysLive = saysLive
        let prevLiveTagText = liveTag.text
        let prevTimeW = timeLabel.measuredWidth
        let prevPnlW = pnlLabel.measuredWidth
        let lang = store.localizer.language
        let clock = store.localizer.clock
        let languageChanged = lastSyncedLanguage != lang
        let clockChanged = lastSyncedClock != clock
        lastSyncedLanguage = lang
        lastSyncedClock = clock
        rebuildViewModel()
        if popoverId == Self.calendarPopoverId {
            syncCalendarModel()
        }
        let layoutChanged = languageChanged
            || clockChanged
            || viewModel.isCollapsed != prevVM.isCollapsed
            || viewModel.moment.isLive != prevVM.moment.isLive
            || viewModel.dateLabel != prevVM.dateLabel
            || viewModel.speed != prevVM.speed
            || viewModel.isDayPnLKnown != prevVM.isDayPnLKnown
            || saysLive != prevSaysLive
            || liveTag.text != prevLiveTagText
            || abs(timeLabel.measuredWidth - prevTimeW) > 0.5
            || abs(pnlLabel.measuredWidth - prevPnlW) > 0.5
            || popoverId == Self.calendarPopoverId
            || popoverId == Self.eventMenuPopoverId
            || calendarPopover.superview != nil
            || eventMenu.superview != nil
        if layoutChanged {
            needsLayout = true
            needsDisplay = true
        } else if viewModel != prevVM {
            needsDisplay = true
        }
    }

    private func rebuildViewModel() {
        viewModel = store.replayTimelineViewModel(
            trackWidth: Double(builtTrackWidth),
            trackHeight: Double(Self.trackHeight)
        )
        applyViewModel()
    }

    private func syncCalendarModel() {
        calendarPopover.localizer = store.localizer
        calendarPopover.viewModel = store.replayEngine.calendarViewModel(localizer: store.localizer)
    }

    private func applyViewModel() {
        let loc = store.localizer
        let labels = store.accessibilityLabels
        let vm = viewModel

        dateLabel.text = vm.dateLabel
        dateButton.setAccessibilityExpanded(store.overlays.popover?.id == Self.calendarPopoverId)
        dateButton.accessibilityTitle = labels.replayCalendarButtonLabel(dateLabel: vm.dateLabel)
        let starts = vm.axis.dayInfo.startsLabel ?? vm.dateLabel
        dateButton.customToolTip = loc.format(
            vm.axis.dayInfo.isHalfDay ? "replayBar.chooseHalfDay" : "replayBar.chooseDay",
            store.explained(starts)
        )

        previousDayButton.accessibilityTitle = labels.replayPreviousDayLabel()
        previousDayButton.toolTip = loc.string("replayBar.previousDay")
        nextDayButton.accessibilityTitle = labels.replayNextDayLabel()
        nextDayButton.toolTip = loc.string("replayBar.nextDay")
        nextDayButton.isEnabled = vm.canStepNextDay

        timeLabel.text = vm.timeLabelET
        pnlLabel.text = vm.formattedDayPnL
        pnlNameLabel.text = loc.string("account.dayPnL")
        pnlLabel.color = pnlColor
        pnlLabel.toolTip = loc.format("replayBar.dayPnL", vm.dateLabel)
        pnlLabel.setAccessibilityLabel(loc.format("replayBar.dayPnL", vm.dateLabel))
        eventsLabel.text = vm.eventsCountText

        playButton.symbolName = vm.isPlaying ? "pause.fill" : "play.fill"
        playButton.accessibilityTitle = labels.replayPlayPauseLabel(isPlaying: vm.isPlaying)
        playButton.toolTip = loc.string(vm.isPlaying ? "replay.pauseTooltip" : "replay.playTooltip")

        speedSegments.segments = ReplaySpeed.allCases.map {
            KeelSegmentItem(id: "\($0.rawValue)", title: $0.label, toolTip: $0.tooltip(localizer: loc))
        }
        speedSegments.selectedId = "\(vm.speed.rawValue)"
        speedSegments.setAccessibilityLabel(loc.string("replayBar.speed"))
        speedButton.title = vm.speed.label
        speedButton.customToolTip = loc.string("replayBar.speedTip")
        speedButton.accessibilityTitle = [loc.string("replayBar.speed"), vm.speed.label].spokenList()

        // Without a connection nothing is live: the bar stands where the last price came in.
        let isConnected = store.connectionState.isConnected
        let shown = store.shownPriceStanding
        // Beside a stock without a price nothing is live, and before the first price nothing is frozen (A117).
        let hasPrice = store.equityOrIndexQuote(forSymbol: store.navigation.activeSymbol)?.hasPrice == true
        saysLive = hasPrice || !isConnected
        liveTag.isStanding = shown != nil
        liveTag.text = loc.string(shown == nil ? "replay.live" : hasPrice ? "common.frozen" : "toolbar.notConnected")
        liveTag.toolTip = isConnected
            ? shown.map { loc.standingHelp($0, now: store.clock.now) } ?? loc.string("replay.liveTooltip") : loc.string("replay.frozenTooltip")

        let detailsSymbol = vm.areTradeDetailsVisible ? "chevron.down" : "chevron.up"
        if detailsButton.symbolName != detailsSymbol {
            detailsButton.symbolName = detailsSymbol
            if PageMotion.isWanted(for: detailsButton, theme: theme) { PageMotion.turn(detailsButton) }
        }
        detailsButton.accessibilityTitle = vm.detailsToggleLabel
        detailsButton.toolTip = loc.format("replayBar.detailsTip", vm.detailsToggleLabel)

        trackView.localizer = loc
        trackView.selectedEventId = {
            if case .timelineEvent(let id) = store.selection { return id }
            return nil
        }()
        trackView.viewModel = vm

        toolTip = vm.isCollapsed ? loc.string("replayBar.expandTip") : nil
        updateBarAccessibility(showsPnL: !pnlLabel.isHidden)
    }

    private var lastBarAccessibilityShowsPnL: Bool?

    private func updateBarAccessibility(showsPnL: Bool) {
        lastBarAccessibilityShowsPnL = showsPnL
        let loc = store.localizer
        let labels = store.accessibilityLabels
        let vm = viewModel
        let isLive = vm.moment.isLive
        let isConnected = store.connectionState.isConnected
        let base = labels.replayTimelineLabel(
            dateLabel: isLive ? vm.dateLabel : WorkspaceDayNames(language: loc.language).translated(store.replayEngine.moment.calendarDate.label),
            timeLabel: vm.timeLabelET, isLive: isLive, isConnected: isConnected
        )
        if !showsPnL, vm.isDayPnLKnown {
            setAccessibilityLabel([base, "\(loc.string("account.dayPnL")) \(vm.formattedDayPnL)"].spokenList())
        } else {
            setAccessibilityLabel(base)
        }
    }

    private var pnlColor: NSColor { viewModel.isZeroDayPnL ? theme.text : viewModel.isPositiveDayPnL ? theme.rise : theme.fall }

    private func applyThemeToControls() {
        previousDayButton.theme = theme
        dateButton.theme = theme
        nextDayButton.theme = theme
        trackView.theme = theme
        playButton.theme = theme
        speedSegments.theme = theme
        speedButton.theme = theme
        detailsButton.theme = theme
        liveTag.theme = theme
        calendarPopover.theme = theme
        eventMenu.theme = theme
        dateLabel.color = theme.glassInk
        timeLabel.color = theme.text
        eventsLabel.color = theme.muted
        pnlNameLabel.color = theme.muted
        pnlLabel.color = pnlColor
        previousDayButton.symbolName = "chevron.left"
        nextDayButton.symbolName = "chevron.right"
    }

    // MARK: - Layout

    override public func layout() {
        super.layout()
        layoutRow()
        syncOverlays()
    }

    /// What the row shows. In a narrow window its parts give way in order (`CHART-BAR.md` §5):
    /// words `Day P&L` below 800, speeds fold below 720 and stay, track shrinks down to `44 pt`,
    /// then the P&L figure leaves, then the time leaves.
    private struct RowForm {
        /// Under 720 pt (the preview docked beside the chart) the speeds fold into one button and stay.
        var foldsSpeeds: Bool
        var gap: CGFloat = 6
        var edge: CGFloat = 12
        var smallestDate: CGFloat = 84
        var showsPnL = true
        /// The figure has its name in a row of 800 pt and more.
        var showsPnLName = false
        var showsTime = true
        var showsTrack = true
        /// The view of the track is 10 pt wider than the track on both sides, for the head of the playhead.
        var trackInset: CGFloat { max(10, gap + 4) }
    }

    private struct RowWidths {
        let date: CGFloat
        let time: CGFloat
        let pnl: CGFloat
        /// The name in front of the figure with its gap; 0 without it.
        let pnlName: CGFloat
        let speed: CGFloat
        let live: CGFloat
        /// Room that these texts can still take while the playhead moves. The track does not take it: a point under the pointer stays where it is.
        let spare: CGFloat
        /// What is left for the track.
        let free: CGFloat
    }

    private static let widestFoldedSpeedWidth: CGFloat = {
        let font = KeelTypography.systemFont(ofSize: KeelControlSize.small.fontSize, weight: .regular)
        let pad = KeelControlSize.small.horizontalPadding * 2
        return ReplaySpeed.allCases
            .map { max(KeelControlSize.small.height, ceil(KeelTypography.measureSingleLine($0.label, font: font).width + pad)) }
            .max() ?? 0
    }()

    private var foldedSpeedWidth: CGFloat {
        max(speedButton.intrinsicContentSize.width, Self.widestFoldedSpeedWidth)
    }

    private func widths(of form: RowForm) -> RowWidths {
        let gap = form.gap
        let icon = Self.iconButtonSize
        let longestDate = max(dateLabel.measuredWidth, viewModel.longestDateLabels.map(dateLabel.width).max() ?? 0)
        let date = max(form.smallestDate, ceil(longestDate) + 14)
        let time = form.showsTime ? ceil(timeLabel.measuredWidth) : 0
        let pnl = ceil(pnlLabel.measuredWidth)
        let pnlNameWidth = ceil(pnlNameLabel.measuredWidth) + 6
        let pnlName = form.showsPnL && form.showsPnLName && viewModel.isDayPnLKnown ? pnlNameWidth : 0
        let speed = form.foldsSpeeds ? foldedSpeedWidth : speedSegments.intrinsicContentSize.width
        // The way back to today stands in the toolbar.
        let liveRoom = saysLive ? liveTag.intrinsicContentSize.width + gap : 0
        let live = viewModel.moment.isLive ? liveRoom : 0
        let longestTime = form.showsTime
            ? ceil(max(timeLabel.measuredWidth, viewModel.longestTimeLabels.map(timeLabel.width).max() ?? 0))
            : 0
        let seenFigure = pnlRoomSeen.day == viewModel.axis.dayInfo.label ? pnlRoomSeen.figure : 0
        let pnlSpare: CGFloat
        if !form.showsPnL {
            pnlSpare = 0
        } else if viewModel.isDayPnLKnown {
            pnlSpare = max(0, seenFigure - pnl)
        } else if seenFigure > 0 {
            pnlSpare = (form.showsPnLName ? pnlNameWidth : 0) + seenFigure + gap
        } else {
            pnlSpare = 0
        }
        let spare = max(0, longestTime - time) + pnlSpare + liveRoom - live
        let leading = form.edge + icon + gap + date + gap + icon + form.trackInset
        let timePart = form.showsTime ? time + gap + 4 : 0
        let pnlPart = form.showsPnL && viewModel.isDayPnLKnown ? pnlName + pnl + gap : 0
        let trailing = form.trackInset + timePart + pnlPart + icon + gap
            + speed + gap + live + icon + form.edge
        return RowWidths(
            date: date, time: time, pnl: pnl, pnlName: pnlName, speed: speed, live: live, spare: spare,
            free: bounds.width - leading - trailing - spare
        )
    }

    /// The widest room that the profit had on the shown trade date: a replay of the same day may know none, and the track stays as it is.
    private var pnlRoomSeen: (day: String, figure: CGFloat) = ("", 0)

    /// Extra width of the chosen zone's widest 12-hour time label beyond New York's (`CHART-BAR.md` §5, A162).
    /// Zero in New York so New York thresholds stay unchanged to the point.
    private var extraTimeWidth: CGFloat {
        let loc = store.localizer
        guard !loc.clock.isNewYork else { return 0 }
        let zoneMax = ceil(viewModel.longestTimeLabels.map(timeLabel.width).max() ?? 0)
        let nyClock = ShownClock(zone: .newYork, format: .hour12)
        let nyPrefixes = viewModel.axis.weekendEndMinute == nil
            ? [""]
            : [TradeDate.Weekday.friday, .saturday, .sunday].map { "\(loc.shortWeekday($0)) " }
        let nySamples = nyPrefixes.flatMap { prefix in
            ["12:00 AM", "12:00 PM"].map { nyClock.withZone(prefix + $0, isChinese: loc.isChinese) }
        }
        let nyMax = ceil(nySamples.map(timeLabel.width).max() ?? 0)
        return max(0, zoneMax - nyMax)
    }

    private func rowForm() -> RowForm {
        let extra = extraTimeWidth
        var form = RowForm(foldsSpeeds: bounds.width < 720 + extra)
        form.showsPnLName = bounds.width >= 800 + extra
        let steps: [(inout RowForm) -> Void] = [
            { $0.showsPnLName = false },
            { $0.foldsSpeeds = true },
            { $0.showsPnL = false },
            { $0.showsTime = false },
            { $0.gap = 4; $0.edge = 8; $0.smallestDate = 76 },
            { $0.gap = 3; $0.edge = 7; $0.smallestDate = 70 },
            { $0.showsTrack = false }
        ]
        for step in steps where widths(of: form).free < Self.smallestTrack {
            step(&form)
        }
        return form
    }

    private func layoutRow() {
        let width = bounds.width
        guard width > 0, bounds.height > 0 else { return }
        let isCollapsed = viewModel.isCollapsed
        let isLive = viewModel.moment.isLive
        let form = rowForm()
        let widths = widths(of: form)
        let gap = isCollapsed ? 6 as CGFloat : form.gap
        let edge = isCollapsed ? 12 as CGFloat : form.edge
        if viewModel.isDayPnLKnown {
            let figure = max(widths.pnl, pnlRoomSeen.day == viewModel.axis.dayInfo.label ? pnlRoomSeen.figure : 0)
            pnlRoomSeen = (viewModel.axis.dayInfo.label, figure)
        }

        let midY = bounds.height * 0.5
        func place(_ view: NSView, x: CGFloat, width w: CGFloat, height h: CGFloat) {
            view.frame = CGRect(x: x, y: (midY - h * 0.5).rounded(), width: w, height: h)
        }

        func placePnL(at x: CGFloat, nameWidth: CGFloat) {
            place(pnlNameLabel, x: x, width: max(0, nameWidth - 6), height: 20)
            place(pnlLabel, x: x + nameWidth, width: widths.pnl, height: 20)
        }

        let showExpandedPnL = form.showsPnL && viewModel.isDayPnLKnown
        let showExpandedPnLName = showExpandedPnL && form.showsPnLName
        trackView.isHidden = isCollapsed || !form.showsTrack
        timeLabel.isHidden = isCollapsed || !form.showsTime
        playButton.isHidden = isCollapsed
        pnlNameLabel.isHidden = !showExpandedPnLName
        pnlLabel.isHidden = !showExpandedPnL
        speedSegments.isHidden = isCollapsed || form.foldsSpeeds
        speedButton.isHidden = isCollapsed || !form.foldsSpeeds
        liveTag.isHidden = !isLive || !saysLive

        let icon = Self.iconButtonSize
        let collapsedDate = max(84 as CGFloat, ceil(dateLabel.measuredWidth) + 14)
        let dateW = isCollapsed ? collapsedDate : widths.date
        var x: CGFloat = edge
        place(previousDayButton, x: x, width: icon, height: icon)
        x += icon + gap
        let dateHeight = dateButton.intrinsicContentSize.height
        place(dateButton, x: x, width: dateW, height: dateHeight)
        place(dateLabel, x: x, width: dateW, height: dateHeight)
        x += dateW + gap
        place(nextDayButton, x: x, width: icon, height: icon)
        x += icon + (!isCollapsed && form.showsTrack ? form.trackInset : gap)

        if isCollapsed {
            // Keep the live tag and round chevron anchored at the trailing edge.
            let collapsedLive = isLive && saysLive ? liveTag.intrinsicContentSize.width + gap : 0
            var rightX = width - edge
            rightX -= icon
            place(detailsButton, x: rightX, width: icon, height: icon)
            if collapsedLive > 0 {
                let liveSize = liveTag.intrinsicContentSize
                rightX -= collapsedLive
                place(liveTag, x: rightX, width: liveSize.width, height: liveSize.height)
            }
            let pnlNameWidth = ceil(pnlNameLabel.measuredWidth) + 6
            let wantsPnLName = viewModel.isDayPnLKnown && width >= 800
            let showCollapsedPnLName = wantsPnLName && x + pnlNameWidth + widths.pnl + gap <= rightX
            let showCollapsedPnL = viewModel.isDayPnLKnown && x + (showCollapsedPnLName ? pnlNameWidth : 0) + widths.pnl + gap <= rightX
            pnlNameLabel.isHidden = !showCollapsedPnLName
            pnlLabel.isHidden = !showCollapsedPnL
            let usedPnLName = showCollapsedPnLName ? pnlNameWidth : 0
            placePnL(at: x, nameWidth: usedPnLName)
            let eventsX = x + (showCollapsedPnL ? usedPnLName + widths.pnl + 12 : 0)
            let eventsWidth = ceil(eventsLabel.measuredWidth) + 2
            place(eventsLabel, x: eventsX, width: eventsWidth, height: 20)
            eventsLabel.isHidden = eventsX + eventsWidth + gap > rightX
            if lastBarAccessibilityShowsPnL != showCollapsedPnL {
                updateBarAccessibility(showsPnL: showCollapsedPnL)
            }
            return
        }

        // Anchor the trailing controls `edge` pt from the right edge so the chevron stays whole with >= 7 pt of air.
        let trailingItemsWidth = (form.showsTime ? widths.time + gap + 4 : 0)
            + (showExpandedPnL ? widths.pnlName + widths.pnl + gap : 0)
            + icon + gap
            + widths.speed + gap
            + widths.live + icon
        let trailingStart = max(x, width - edge - trailingItemsWidth)
        if form.showsTrack {
            let liveTrackW = max(Self.smallestTrack, (trailingStart - widths.spare - form.trackInset - x).rounded(.down))
            if abs(liveTrackW - builtTrackWidth) >= 1 {
                builtTrackWidth = liveTrackW
                rebuildViewModel()
            }
            trackView.placeTrack(CGRect(
                x: x,
                y: (midY - Self.trackHeight * 0.5).rounded(),
                width: builtTrackWidth,
                height: Self.trackHeight
            ))
        }

        x = trailingStart
        if form.showsTime {
            place(timeLabel, x: x, width: widths.time, height: 20)
            x += widths.time + gap + 4
        }
        if showExpandedPnL {
            placePnL(at: x, nameWidth: widths.pnlName)
            x += widths.pnlName + widths.pnl + gap
        }
        place(playButton, x: x, width: icon, height: icon)
        x += icon + gap
        place(speedSegments, x: x, width: widths.speed, height: speedSegments.intrinsicContentSize.height)
        place(speedButton, x: x, width: widths.speed, height: speedButton.intrinsicContentSize.height)
        x += widths.speed + gap
        eventsLabel.isHidden = true
        let liveSize = liveTag.intrinsicContentSize
        place(liveTag, x: x, width: liveSize.width, height: liveSize.height)
        x += widths.live
        place(detailsButton, x: x, width: icon, height: icon)
        if lastBarAccessibilityShowsPnL != showExpandedPnL {
            updateBarAccessibility(showsPnL: showExpandedPnL)
        }
    }

    private func syncOverlays() {
        let popover = store.isLocked ? nil : store.overlays.popover
        let root = PageOverlaySupport.rootView(of: self)

        if popover?.id == Self.calendarPopoverId {
            PageOverlaySupport.attach(calendarPopover, to: root)
            let anchor = (!isHiddenOrHasHiddenAncestor && bounds.width > 0 && dateButton.bounds.width > 0)
                ? root.convert(dateButton.bounds, from: dateButton)
                : (PageOverlaySupport.rect(of: popover?.anchor) ?? defaultCalendarAnchor(in: root))
            calendarPopover.place(at: anchor, within: root.bounds)
        } else if calendarPopover.superview != nil {
            calendarPopover.removeFromSuperview()
        }

        if popover?.id == Self.eventMenuPopoverId, let anchor = PageOverlaySupport.rect(of: popover?.anchor) {
            eventMenu.show(rows: eventMenuRows(), at: anchor, in: root)
        } else {
            eventMenu.hide()
        }
    }

    /// `Trade › Replay Day…` carries no anchor: the date button while it is on screen, otherwise the middle under the toolbar.
    private func defaultCalendarAnchor(in root: NSView) -> CGRect {
        if !isHiddenOrHasHiddenAncestor, bounds.width > 0 {
            return root.convert(dateButton.bounds, from: dateButton)
        }
        return CGRect(x: root.bounds.midX - 40, y: KeelMetrics.toolbarHeight - 8, width: 80, height: 8)
    }

    // MARK: - Pointer & Drawing

    override public func mouseDown(with event: NSEvent) {
        guard viewModel.isCollapsed else {
            super.mouseDown(with: event)
            return
        }
        Task { @MainActor [weak self] in
            await self?.store.setReplayTimelineCollapsed(false)
        }
    }

    override public var ground: NSColor { theme.background }
}

extension MainWindowController {
    /// True while the replay track has the keyboard: Space plays and the arrow keys move through the day (`timeline.js` `key`).
    static func isReplayTimelineFocused(in window: NSWindow?) -> Bool {
        window?.firstResponder is ReplayTrackView
    }
}

// MARK: - Track

/// The trade date from `8:00 PM` the evening before (Sunday `6:00 PM` for a Monday) to `8:00 PM`, drawn on one strip.
///
/// A press jumps to that minute and a drag moves the playhead; a mark selects its event and jumps to it.
@MainActor
public final class ReplayTrackView: KeelFlippedView, KeelThemeable {
    /// Room around the strip for the playhead's knob and for marks at the ends of the day.
    static let margin = NSEdgeInsets(top: 6, left: 10, bottom: 2, right: 10)

    public var viewModel: ReplayTimelineViewModel {
        didSet {
            syncTrackAccessibility()
            if let point = lastPointerPoint {
                updateHoverToolTip(at: point)
            }
            needsDisplay = true
        }
    }

    public var localizer: Localizer {
        didSet {
            guard localizer != oldValue else { return }
            let tip = localizer.string("replayBar.trackTip")
            cachedDayPnLTitle = localizer.string("account.dayPnL")
            setAccessibilityLabel(tip)
            syncTrackAccessibility()
            if let point = lastPointerPoint {
                updateHoverToolTip(at: point)
            } else {
                toolTip = tip
            }
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var selectedEventId: String? {
        didSet {
            guard selectedEventId != oldValue else { return }
            needsDisplay = true
        }
    }

    /// What a mark says in the user's language.
    var markText: (ReplayTimelineMark) -> (time: String, text: String) = { ("", $0.pins.first?.tooltip ?? "") }
    /// What the track says at a minute of the day.
    var trackText: (Int) -> String = { _ in "" }
    var onMoveToMinute: ((Int) -> Void)?
    var onSelectEvent: ((ReplayTimelineEventPin) -> Void)?
    var onEventMenu: ((ReplayTimelineEventPin, CGPoint) -> Void)?

    private var isDraggingPlayhead = false
    /// A press on a mark: a click without a movement chooses it, a pull takes the knob along (`A102`).
    private var pressedMark: (mark: ReplayTimelineMark, at: CGPoint)?
    private var hoveredMarkId: String?
    /// Last pointer position in this view while the pointer is on the track; nil when elsewhere (`A159`).
    private var lastPointerPoint: CGPoint?
    private var cachedDayPnLTitle: String
    private var lastSpokenValue: String?
    private var trackingAreaRef: NSTrackingArea?

    init(viewModel: ReplayTimelineViewModel, localizer: Localizer, theme: KeelTheme) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.cachedDayPnLTitle = localizer.string("account.dayPnL")
        super.init(frame: .zero)
        let tip = localizer.string("replayBar.trackTip")
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityLabel(tip)
        toolTip = tip
        syncTrackAccessibility()
    }

    private func syncTrackAccessibility() {
        let spoken: String
        if viewModel.isDayPnLKnown {
            spoken = [viewModel.timeLabelET, "\(cachedDayPnLTitle) \(viewModel.formattedDayPnL)"].spokenList()
        } else {
            spoken = viewModel.timeLabelET
        }
        if lastSpokenValue != spoken {
            lastSpokenValue = spoken
            setAccessibilityValue(spoken)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    /// The keys walk the day. After a click they still would, but only a key draws the ring (`PLAN.md` A208).
    private var showsRing = false { didSet { if showsRing != oldValue { needsDisplay = true } } }

    override public func becomeFirstResponder() -> Bool {
        showsRing = NSApp.currentEvent?.type == .keyDown
        return super.becomeFirstResponder()
    }

    override public func resignFirstResponder() -> Bool {
        showsRing = false
        return super.resignFirstResponder()
    }

    override public func keyDown(with event: NSEvent) {
        showsRing = true
        super.keyDown(with: event)
    }

    func placeTrack(_ rect: CGRect) {
        let margin = Self.margin
        frame = CGRect(
            x: rect.minX - margin.left,
            y: rect.minY - margin.top,
            width: rect.width + margin.left + margin.right,
            height: rect.height + margin.top + margin.bottom
        )
    }

    /// The strip itself inside this view.
    public var trackRect: CGRect {
        CGRect(
            x: Self.margin.left,
            y: Self.margin.top,
            width: max(0, bounds.width - Self.margin.left - Self.margin.right),
            height: max(0, bounds.height - Self.margin.top - Self.margin.bottom)
        )
    }

    /// Marks at their times; neighbours that would touch are one mark.
    public var markPositions: [(mark: ReplayTimelineMark, x: CGFloat)] {
        viewModel.marks(trackWidth: Double(trackRect.width), minGap: 7.5).map { ($0, trackRect.minX + CGFloat($0.x)) }
    }

    private func mark(at point: CGPoint) -> ReplayTimelineMark? {
        let candidates = markPositions.filter { abs($0.x - point.x) <= 10 && abs(point.y - trackRect.midY) <= 10 }
        return candidates.min { abs($0.x - point.x) < abs($1.x - point.x) }?.mark
    }

    override public func accessibilityChildren() -> [Any]? {
        markPositions.map { mark, x in
            let words = markText(mark)
            return PageAccessibilityElement.make(
                label: words.text,
                value: words.time,
                rect: CGRect(x: x - 5, y: trackRect.midY - 10, width: 10, height: 20),
                in: self,
                isSelected: mark.pins.contains { $0.event.id == selectedEventId }
            ) { [weak self] in self?.select(mark) }
        }
    }

    private func select(_ mark: ReplayTimelineMark) {
        if let pin = mark.pin(after: selectedEventId) { onSelectEvent?(pin) }
    }

    private func minute(at point: CGPoint) -> Int {
        viewModel.axis.relativeMinute(
            atX: Double(min(trackRect.width, max(0, point.x - trackRect.minX))),
            trackWidth: Double(trackRect.width)
        )
    }

    // MARK: - Pointer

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

    override public func mouseEntered(with event: NSEvent) {
        updatePointerHover(at: convert(event.locationInWindow, from: nil))
    }

    override public func mouseMoved(with event: NSEvent) {
        updatePointerHover(at: convert(event.locationInWindow, from: nil))
    }

    private func updatePointerHover(at point: CGPoint) {
        lastPointerPoint = point
        let mark = mark(at: point)
        updateHoverToolTip(at: point, mark: mark)
        if mark?.id != hoveredMarkId {
            hoveredMarkId = mark?.id
            needsDisplay = true
        }
    }

    private func updateHoverToolTip(at point: CGPoint, mark: ReplayTimelineMark? = nil) {
        let hit = mark ?? self.mark(at: point)
        toolTip = hit.map(markText).map { "\($0.time) \u{00B7} \($0.text)" } ?? bandTooltip(at: point)
    }

    private func bandTooltip(at point: CGPoint) -> String {
        let x = Double(point.x - trackRect.minX)
        if let closed = viewModel.axis.closedFromMinute,
           x >= viewModel.axis.xPosition(forRelativeMinute: closed, trackWidth: Double(trackRect.width)) {
            return localizer.format("replayBar.closedHalfDay", viewModel.dateLabel)
        }
        return "\(trackText(minute(at: point)))\n\(localizer.string("replayBar.trackTip"))"
    }

    override public func mouseExited(with event: NSEvent) {
        lastPointerPoint = nil
        hoveredMarkId = nil
        toolTip = localizer.string("replayBar.trackTip")
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        showsRing = false
        press(at: convert(event.locationInWindow, from: nil))
    }

    override public func mouseDragged(with event: NSEvent) {
        drag(to: convert(event.locationInWindow, from: nil))
    }

    override public func mouseUp(with event: NSEvent) {
        release()
    }

    override public func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let mark = mark(at: point), let pin = mark.pins.first(where: { $0.event.id == selectedEventId }) ?? mark.pins.first {
            onEventMenu?(pin, point)
        }
    }

    func press(at point: CGPoint) {
        pressedMark = nil
        if let mark = mark(at: point) {
            isDraggingPlayhead = false
            pressedMark = (mark, point)
        } else {
            isDraggingPlayhead = true
            onMoveToMinute?(minute(at: point))
        }
    }

    func release() {
        isDraggingPlayhead = false
        guard let pressed = pressedMark else { return }
        pressedMark = nil
        select(pressed.mark)
    }

    func drag(to point: CGPoint) {
        if let pressed = pressedMark, hypot(point.x - pressed.at.x, point.y - pressed.at.y) > 3 {
            pressedMark = nil
            isDraggingPlayhead = true
        }
        guard isDraggingPlayhead else { return }
        onMoveToMinute?(minute(at: point))
    }

    override public func accessibilityPerformIncrement() -> Bool {
        onMoveToMinute?(viewModel.moment.relativeMinuteET + 5)
        return true
    }

    override public func accessibilityPerformDecrement() -> Bool {
        onMoveToMinute?(viewModel.moment.relativeMinuteET - 5)
        return true
    }

    // MARK: - Drawing

    override public func draw(_ dirtyRect: NSRect) {
        let track = trackRect
        guard track.width > 0, track.height > 0 else { return }

        for band in viewModel.sessionBands {
            bandColor(band.session).setFill()
            CGRect(x: track.minX + CGFloat(band.x), y: track.minY, width: CGFloat(band.width), height: track.height).fill()
        }
        if let closed = viewModel.axis.closedFromMinute {
            let rawX = CGFloat(viewModel.axis.xPosition(forRelativeMinute: closed, trackWidth: Double(track.width)))
            let x = track.minX + min(track.width, max(0, rawX))
            drawHatching(in: CGRect(x: x, y: track.minY, width: max(0, track.maxX - x), height: track.height))
        }
        if let futureX = viewModel.futureRegionStartX {
            let clampedX = min(track.width, max(0, CGFloat(futureX)))
            theme.background.withAlphaComponent(0.55).setFill()
            CGRect(x: track.minX + clampedX, y: track.minY, width: max(0, track.width - clampedX), height: track.height)
                .fill(using: .sourceOver)
        }
        for gap in connectionGaps(in: track) {
            theme.warningFill.withAlphaComponent(0.35).setFill()
            gap.fill(using: .sourceOver)
        }

        if viewModel.pnlCurvePoints.count > 1 {
            drawZeroLine(in: track)
            drawCurve(in: track)
        }

        let playheadX = track.minX + min(track.width, max(0, CGFloat(viewModel.playheadX)))
        theme.tint.setFill()
        CGRect(x: playheadX - 1, y: track.minY, width: 2, height: track.height).fill()

        for mark in markPositions {
            drawMark(mark.mark, atX: mark.x, midY: track.minY + 14, in: track)
        }

        KeelDrawing.fillRoundedRect(
            CGRect(x: playheadX - 6, y: track.minY - 3, width: 12, height: 6),
            radius: 3,
            color: theme.tint
        )
        if showsRing, window?.firstResponder === self {
            KeelDrawing.drawFocusRing(track, radius: 4, color: theme.focusRing)
        }
    }

    private func bandColor(_ session: SessionKind) -> NSColor {
        switch session {
        case .regular: return theme.controlFill
        case .overnight: return theme.overnightTrack
        default: return theme.sunk
        }
    }

    private func drawHatching(in rect: CGRect) {
        guard rect.width > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: rect).addClip()
        theme.faint.withAlphaComponent(0.35).setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1
        var x = rect.minX - rect.height
        while x < rect.maxX {
            path.move(to: CGPoint(x: x, y: rect.maxY))
            path.line(to: CGPoint(x: x + rect.height, y: rect.minY))
            x += 5
        }
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A lost connection covers the time it lasted. One entry can stand for several interruptions (`A102`, `PRF-outage-2`).
    func connectionGaps(in track: CGRect) -> [CGRect] {
        let (axis, width) = (viewModel.axis, track.width)
        let maxRight = viewModel.futureRegionStartX.map { min(width, CGFloat($0)) } ?? width
        func x(_ minute: Int) -> CGFloat { CGFloat(axis.xPosition(forRelativeMinute: minute, trackWidth: Double(width))) }
        return viewModel.interruptions.map { gap in
            let (from, to) = (max(0, x(gap.lowerBound)), min(maxRight, x(gap.upperBound)))
            let barWidth = max(3, to - from)
            let left = max(0, min(from, maxRight - barWidth))
            return CGRect(x: track.minX + left, y: track.minY, width: min(barWidth, maxRight), height: track.height)
        }
    }

    private func drawZeroLine(in track: CGRect) {
        let zero = NSBezierPath()
        zero.lineWidth = 1
        zero.setLineDash([2, 2], count: 2, phase: 0)
        zero.move(to: CGPoint(x: track.minX, y: track.midY))
        zero.line(to: CGPoint(x: track.maxX, y: track.midY))
        theme.line.setStroke()
        zero.stroke()
    }

    private func drawCurve(in track: CGRect) {
        let points = viewModel.pnlCurvePoints
        let curve = NSBezierPath()
        curve.lineWidth = 1.4
        curve.lineJoinStyle = .round
        for (index, point) in points.enumerated() {
            let target = CGPoint(x: track.minX + CGFloat(point.x), y: track.minY + CGFloat(point.y))
            if index == 0 { curve.move(to: target) } else { curve.line(to: target) }
        }
        theme.accent.setStroke()
        curve.stroke()
    }

    private func drawMark(_ mark: ReplayTimelineMark, atX x: CGFloat, midY: CGFloat, in track: CGRect) {
        let isSelected = mark.pins.contains { $0.event.id == selectedEventId }

        var size = CGSize(width: 7, height: 7)
        var radius: CGFloat = 3.5
        let color: NSColor
        switch mark.kind {
        case .fill:
            color = theme.accent
        case .order:
            // Not the red of a loss: a placed order is no bad news.
            color = theme.text
            radius = 1
        case .cancel:
            color = theme.faint
            radius = 1
        case .alert:
            color = theme.warningFill
        case .connection:
            color = theme.text
            size = CGSize(width: 3, height: 10)
            radius = 1
        case .news:
            color = theme.muted
            size = CGSize(width: 5, height: 5)
            radius = 2.5
        }
        // Several events in one mark make it wider.
        if mark.pins.count > 1 { size.width += 3 }
        let ring: CGFloat = isSelected ? 2 : 1.5
        let halfOuter = size.width * 0.5 + ring
        let drawX = track.width >= halfOuter * 2
            ? min(track.maxX - halfOuter, max(track.minX + halfOuter, x))
            : track.midX
        if isSelected || mark.id == hoveredMarkId {
            KeelDrawing.fillRoundedRect(
                CGRect(x: drawX - 10, y: midY - 10, width: 20, height: 20),
                radius: 10,
                color: theme.hoverOverlay
            )
        }
        let dot = CGRect(x: drawX - size.width * 0.5, y: midY - size.height * 0.5, width: size.width, height: size.height)
        KeelDrawing.fillRoundedRect(
            dot.insetBy(dx: -ring, dy: -ring),
            radius: radius + ring,
            color: isSelected ? theme.tint : theme.background
        )
        KeelDrawing.fillRoundedRect(dot, radius: radius, color: color)
    }
}

/// Green `Live` tag of the replay bar; the green stays green when rise and fall are swapped.
@MainActor
final class ReplayLiveTagView: KeelFlippedView, KeelThemeable {
    var text: String = "" {
        didSet {
            setAccessibilityLabel(text)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    /// The prices of the day stand still: nothing here is live.
    var isStanding = false {
        didSet { if oldValue != isStanding { needsDisplay = true } }
    }

    private static var font: NSFont { KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false) }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(KeelTypography.measureSingleLine(text, font: Self.font).width) + 16, height: KeelControlSize.small.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: KeelControlSize.medium.cornerRadius, color: isStanding ? theme.warningSoft : theme.baseGreenSoft)
        KeelTypography.drawSingleLine(text, in: bounds, font: Self.font, color: isStanding ? theme.warning : theme.baseGreen, alignment: .center)
    }
}
