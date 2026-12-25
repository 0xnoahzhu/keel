import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// The popover of the toolbar's bell, `441 × 540` on glass: `Notifications` with its grey-lens filter bar, and `Alerts`
/// (`FEATURE-SPEC.md` §1 and §7, `TEXT-SIZES.md` §5, `GLASS-ALL.md` §4).
@MainActor
public final class BellPopoverController: NSViewController {
    public static let preferredBodySize = CGSize(width: 441, height: 550)

    public let store: KeelStore
    public let popoverView: KeelPopoverView
    let coordinator: AlertsCoordinator
    let bodyView: BellPopoverBodyView

    public var theme: KeelTheme {
        didSet {
            hostView.theme = theme
            popoverView.theme = theme
            bodyView.theme = theme
        }
    }

    private let hostView: BellPopoverHostView
    private var observerToken: UUID?
    private var wasOpen = false
    private var keyboardLoan = AlertsKeyboardLoan()

    public init(store: KeelStore, theme: KeelTheme = .default, coordinator: AlertsCoordinator? = nil) {
        self.store = store
        self.theme = theme
        let shared = coordinator ?? AlertsCoordinator(store: store)
        self.coordinator = shared
        let body = BellPopoverBodyView(coordinator: shared, theme: theme)
        bodyView = body
        let popover = KeelPopoverView(
            contentView: body,
            contentInsets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0),
            theme: theme
        )
        popoverView = popover
        hostView = BellPopoverHostView(popoverView: popover, theme: theme)
        super.init(nibName: nil, bundle: nil)

        let close: () -> Void = { [weak self] in
            guard let self, self.coordinator.notifications.isPopoverOpen else { return }
            self.store.closePopover()
        }
        popover.onCancel = close
        hostView.onDismissOutside = close
        shared.listen { [weak self] in self?.refresh() }
        observerToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store else { return false }
            let open = !store.isLocked && store.overlays.popover?.id == "notifications.bell"
            return open || (self?.wasOpen == true)
        }) { [weak self] in
            self?.refresh()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = hostView
    }

    public func stop() {
        observerToken.map(store.removeObserver)
        observerToken = nil
    }

    private func refresh() {
        let isOpen = coordinator.notifications.isPopoverOpen
        if isOpen {
            bodyView.refresh()
            if !wasOpen {
                keyboardLoan.begin(for: bodyView, keyboard: coordinator.menus.keyboard)
                bodyView.scrollToTop()
                // The keys belong to the list as soon as the window has shown the popover.
                Task { @MainActor [weak self] in
                    guard let self, self.coordinator.notifications.isPopoverOpen else { return }
                    // `Move Level…` in a notice of macOS opens the bell with the field in it: then they belong to the field.
                    if !self.bodyView.alertsTab.giveKeysToLevelField() { self.bodyView.reclaimKeys() }
                }
            }
        }
        let hasClosed = wasOpen && !isOpen
        wasOpen = isOpen
        if hasClosed {
            keyboardLoan.end(for: bodyView, keyboard: coordinator.menus.keyboard)
            coordinator.forgetLevel()
        }
    }

    public func place(at anchor: CGRect, within windowBounds: CGRect) {
        hostView.frame = windowBounds
        let placementBounds = CGRect(
            x: 8,
            y: 8,
            width: max(280, windowBounds.width - 16),
            height: max(280, windowBounds.height - 16)
        )
        _ = popoverView.place(
            at: anchor,
            bodySize: CGSize(
                width: Self.preferredBodySize.width,
                height: min(Self.preferredBodySize.height, max(240, placementBounds.maxY - anchor.maxY - 20))
            ),
            preferredSide: .bottom,
            alignment: .end,
            gap: 8,
            bounds: placementBounds
        )
    }
}

@MainActor
private final class BellPopoverHostView: KeelFlippedView, KeelThemeable {
    let popoverView: KeelPopoverView
    var theme: KeelTheme
    var onDismissOutside: (() -> Void)?

    init(popoverView: KeelPopoverView, theme: KeelTheme) {
        self.popoverView = popoverView
        self.theme = theme
        super.init(frame: .zero)
        addSubview(popoverView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(point) {
            onDismissOutside?()
        }
    }
}

/// One grey-lens glass capsule for the bell's `All | Unread | Trading | Connection` filter bar
/// (`GLASS-ALL.md` §4, `TEXT-SIZES.md` §2 & §4: `24 pt` tall, `2 pt` inset, `12 pt` text, weight `400` at rest / `600` chosen,
/// width reserved at `600` so nothing shifts when switching, hairlines between unselected pieces, never blue).
@MainActor
final class BellFilterBarView: NSView, KeelThemeable {
    static let barHeight: CGFloat = KeelMetrics.controlHeightSmall // 24 pt
    static let inset: CGFloat = 2
    static let regularFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: false)
    static let chosenFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: false)

    var items: [NotificationFilterChip] = [] {
        didSet {
            guard items != oldValue else { return }
            let titlesChanged = items.map(\.title) != oldValue.map(\.title) || items.map(\.id) != oldValue.map(\.id)
            if titlesChanged {
                invalidateIntrinsicContentSize()
                needsLayout = true
            }
            syncLens(glide: !titlesChanged)
            wordsView.needsDisplay = true
        }
    }

    var onSelect: ((NotificationPopoverFilter) -> Void)?

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            bar.theme = theme
            bar.tint = theme.glassBar
            bar.plainFill = Self.plainBarFill(for: theme)
            lens.theme = theme
            wordsView.needsDisplay = true
        }
    }

    var itemTitles: [String] { items.map(\.title) }
    var selectedId: NotificationPopoverFilter? { items.first(where: \.isSelected)?.id }

    private final class FlippedOverlay: NSView {
        var onDraw: (() -> Void)?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) { onDraw?() }
    }

    let bar: KeelGlassBody
    let lens: KeelGlassLens
    private let wordsView = FlippedOverlay()
    private var hasPlacedLens = false
    private var lastRowMetrics: (y: CGFloat, height: CGFloat) = (0, 0)
    private var hoveredIndex: Int? {
        didSet { if hoveredIndex != oldValue { wordsView.needsDisplay = true } }
    }
    private var pressedIndex: Int? {
        didSet { if pressedIndex != oldValue { wordsView.needsDisplay = true } }
    }
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme = .default) {
        self.theme = theme
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        bar.plainFill = Self.plainBarFill(for: theme)
        wordsView.onDraw = { [weak self] in self?.drawWords() }
        addSubview(bar)
        addSubview(lens)
        addSubview(wordsView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func becomeFirstResponder() -> Bool {
        wordsView.needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        wordsView.needsDisplay = true
        return super.resignFirstResponder()
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override func layout() {
        super.layout()
        layoutParts()
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen, bounds.width > 0, !items.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    private static func plainBarFill(for theme: KeelTheme) -> NSColor {
        NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .accessibilityHighContrastDarkAqua, .aqua, .accessibilityHighContrastAqua])
            let isDark = (match == .darkAqua || match == .accessibilityHighContrastDarkAqua)
            return isDark
                ? KeelTheme.srgb(0xFF, 0xFF, 0xFF, alpha: 0.10)
                : KeelTheme.srgb(0x00, 0x00, 0x00, alpha: 0.06)
        }
    }

    /// Every segment's width is measured in weight `600` so switching selection never moves any item.
    private func reservedWidths() -> [CGFloat] {
        items.map { item in
            let w = KeelTypography.measureSingleLine(item.title, font: Self.chosenFont).width
            return max(30, ceil(w + 18))
        }
    }

    override var intrinsicContentSize: NSSize {
        let total = reservedWidths().reduce(0, +) + Self.inset * 2
        return NSSize(width: max(60, ceil(total)), height: Self.barHeight)
    }

    func itemFrames() -> [CGRect] {
        guard !items.isEmpty, bounds.width > Self.inset * 2, bounds.height > Self.inset * 2 else { return [] }
        let inner = bounds.insetBy(dx: Self.inset, dy: Self.inset)
        let widths = reservedWidths()
        let sum = max(1, widths.reduce(0, +))
        let extra = inner.width - sum
        var x = inner.minX
        var rects: [CGRect] = []
        for w in widths {
            let share = extra >= 0 ? (w + extra / CGFloat(widths.count)) : (w * inner.width / sum)
            rects.append(CGRect(x: x, y: inner.minY, width: max(0, share), height: inner.height))
            x += share
        }
        return rects
    }

    @discardableResult
    func select(id: NotificationPopoverFilter) -> Bool {
        guard items.contains(where: { $0.id == id }) else { return false }
        onSelect?(id)
        return true
    }

    private func layoutParts() {
        let target = bounds.width > 0 && bounds.height > 0 ? bounds : .zero
        if bar.frame != target { bar.frame = target }
        if wordsView.frame != target { wordsView.frame = target }
        syncLens(glide: false)
    }

    private func syncLens(glide shouldGlide: Bool) {
        let frames = itemFrames()
        guard bounds.width > 0, bounds.height > 0,
              let selIdx = items.firstIndex(where: \.isSelected),
              frames.indices.contains(selIdx) else {
            lens.isHidden = true
            return
        }
        lens.isHidden = false
        let target = frames[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let rowChanged = abs(lastRowMetrics.y - target.minY) > 0.25 || abs(lastRowMetrics.height - target.height) > 0.25
        let canGlide = shouldGlide && !rowChanged && hasPlacedLens
            && !isHiddenOrHasHiddenAncestor && window != nil && !OffscreenRenderer.isRenderingOffscreen
        if canGlide {
            lens.glide(to: place, low: frames[0].minX, high: frames.last!.maxX)
        } else {
            lastRowMetrics = (target.minY, target.height)
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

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
        let pt = convert(event.locationInWindow, from: nil)
        hoveredIndex = itemFrames().firstIndex { $0.contains(pt) }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = itemFrames().firstIndex(where: { $0.contains(pt) }) else { return }
        pressedIndex = idx
        _ = select(id: items[idx].id)
    }

    override func mouseUp(with event: NSEvent) {
        pressedIndex = nil
    }

    override func keyDown(with event: NSEvent) {
        guard !items.isEmpty else {
            super.keyDown(with: event)
            return
        }
        let cur = items.firstIndex(where: \.isSelected) ?? 0
        switch event.keyCode {
        case 123: // Left arrow
            let next = (cur - 1 + items.count) % items.count
            _ = select(id: items[next].id)
        case 124: // Right arrow
            let next = (cur + 1) % items.count
            _ = select(id: items[next].id)
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityChildren() -> [Any]? {
        zip(items, itemFrames()).map { item, frame in
            let el = PageAccessibilityElement.make(
                label: item.title,
                value: item.isSelected ? "1" : "0",
                rect: frame,
                in: self,
                onPress: { [weak self] in _ = self?.select(id: item.id) }
            )
            el.setAccessibilityRole(.radioButton)
            return el
        }
    }

    private func drawWords() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let frames = itemFrames()
        let selectedIdx = items.firstIndex(where: \.isSelected)

        // Subtle vertical hairlines between adjacent unselected segments.
        if frames.count > 1 {
            let lineH = max(8, bounds.height - 10)
            let lineY = (bounds.height - lineH) * 0.5
            theme.line.setFill()
            for idx in 0..<(frames.count - 1) {
                if idx == selectedIdx || idx + 1 == selectedIdx { continue }
                let x = frames[idx].maxX.rounded() - 0.25
                CGRect(x: x, y: lineY, width: 0.5, height: lineH).fill()
            }
        }

        for (idx, item) in items.enumerated() where idx < frames.count {
            let rect = frames[idx]
            let isSelected = item.isSelected
            let radius = rect.height * 0.5
            if pressedIndex == idx {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassPress)
            } else if hoveredIndex == idx, !isSelected {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.glassHover)
            }
            if isSelected, theme.increaseContrast, let edge = theme.controlEdge {
                let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
                if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                    KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, radius - 0.5), color: edge)
                }
            }
            let font = isSelected ? Self.chosenFont : Self.regularFont
            let color = isSelected ? theme.glassInk : theme.muted
            KeelTypography.drawSingleLine(item.title, in: rect, font: font, color: color, alignment: .center)
        }

        if window?.firstResponder === self {
            KeelDrawing.drawFocusRing(bounds.insetBy(dx: 0.5, dy: 0.5), radius: bounds.height * 0.5, color: theme.focusRing)
        }
    }
}

/// The contents of the popover: the tabs with the gear and `See All`, then the list of the chosen tab.
@MainActor
final class BellPopoverBodyView: AlertsSurfaceView, KeelKeyboardFirst {
    var firstForKeyboard: NSView? { self }

    private static let tabsWidth: CGFloat = 220
    private static let topPadding: CGFloat = 10
    private static let bottomPadding: CGFloat = 8

    private let coordinator: AlertsCoordinator
    private var model: NotificationsViewModel { coordinator.notifications }

    override var theme: KeelTheme {
        didSet {
            tabs.theme = theme
            settingsButton.theme = theme
            seeAllButton.theme = theme
            filterBar.theme = theme
            markAllButton.theme = theme
            note.theme = theme
            list.theme = theme
            alertsTab.theme = theme
        }
    }

    let tabs: KeelTabBar
    let settingsButton: KeelIconButton
    let seeAllButton: KeelButton
    let filterBar: BellFilterBarView
    let markAllButton: KeelButton
    let note: AlertsNoteStripView
    let list: NotificationListView
    let listScroll: AlertsScrollColumn
    let alertsTab: AlertsTabView
    let alertsScroll: AlertsScrollColumn
    private var menuTargetId: String?
    private var selectedId: String?

    init(coordinator: AlertsCoordinator, theme: KeelTheme) {
        self.coordinator = coordinator
        tabs = KeelTabBar(tabs: [], style: .content, equalWidths: true, theme: theme)
        settingsButton = KeelIconButton(symbolName: "gearshape", accessibilityTitle: "", sizeStyle: .bar30, isBordered: true, theme: theme)
        seeAllButton = KeelButton(title: "", size: .largeCapsule, theme: theme)
        filterBar = BellFilterBarView(theme: theme)
        markAllButton = KeelButton(title: "", role: .standard, size: .small, theme: theme)
        markAllButton.titleSize = 12
        note = AlertsNoteStripView(insets: NSEdgeInsets(top: 2, left: 10, bottom: 6, right: 10), theme: theme)
        list = NotificationListView(metrics: .popover, theme: theme)
        listScroll = AlertsScrollColumn(documentView: list)
        alertsTab = AlertsTabView(coordinator: coordinator, theme: theme)
        alertsScroll = AlertsScrollColumn(documentView: alertsTab)
        super.init(theme: theme)
        keyboard = coordinator.menus.keyboard
        [tabs, settingsButton, seeAllButton, filterBar, markAllButton, note, listScroll, alertsScroll, alertsTab.note, alertsTab.quietBar].forEach(addSubview)
        connect()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        refresh()
    }

    /// What no control used climbs to the window; `AlertsCoordinator.handleKey` hears it there.
    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) { reclaimKeys() }

    private func connect() {
        tabs.onSelectTab = { [weak self] id in
            guard let self, let tab = NotificationPopoverTab(rawValue: id) else { return }
            self.model.chooseTab(tab)
            self.reclaimKeys()
        }
        settingsButton.onAction = { [weak self] in self?.model.openSettings() }
        seeAllButton.onAction = { [weak self] in self?.run { await $0.notifications.seeAll() } }
        filterBar.onSelect = { [weak self] filter in
            self?.model.chooseFilter(filter)
            self?.reclaimKeys()
        }
        markAllButton.onAction = { [weak self] in
            self?.run { await $0.notifications.markAllRead() }
            self?.reclaimKeys()
        }
        // A click follows the notification. What it leads to is on the page behind, so the popover goes away.
        list.onPick = { [weak self] id in self?.run { await $0.openFromPopover(id) } }
        list.onReplay = { [weak self] id in self?.run { await $0.perform(.replayMoment, on: id) } }
        list.onDismiss = { [weak self] id in
            self?.run { await $0.notifications.delete(id) }
            self?.reclaimKeys()
        }
        list.onOpenMenu = { [weak self] id, point, view in
            self?.menuTargetId = id
            self?.coordinator.openMenu(for: id, at: point, in: view)
        }
    }

    private func run(_ action: @escaping @MainActor (AlertsCoordinator) async -> Void) {
        Task { @MainActor [coordinator] in
            await action(coordinator)
        }
    }

    func scrollToTop() {
        listScroll.documentView?.scroll(.zero)
        alertsScroll.documentView?.scroll(.zero)
    }

    // MARK: Contents

    func refresh() {
        let model = model
        tabs.setAccessibilityLabel(model.store.localizer.string("a11y.notificationsBell"))
        tabs.tabs = NotificationPopoverTab.allCases.map { KeelTabItem(id: $0.rawValue, title: model.tabTitle($0)) }
        tabs.selectedTabId = model.tab.rawValue
        settingsButton.toolTip = model.settingsTooltip
        settingsButton.setAccessibilityLabel(model.settingsTooltip)
        seeAllButton.title = model.seeAllTitle
        seeAllButton.customToolTip = model.seeAllTooltip
        setAccessibilityLabel(model.tabTitle(model.tab))

        let showsAlerts = model.tab == .alerts
        listScroll.isHidden = showsAlerts
        filterBar.isHidden = showsAlerts
        markAllButton.isHidden = showsAlerts
        note.isHidden = showsAlerts
        alertsScroll.isHidden = !showsAlerts
        alertsTab.note.isHidden = !showsAlerts
        alertsTab.quietBar.isHidden = !showsAlerts
        filterBar.items = model.filterChips
        filterBar.setAccessibilityLabel(model.tabTitle(.notifications))
        if showsAlerts {
            if alertsTab.refresh() {
                needsLayout = true
            }
        } else {
            markAllButton.title = model.markAllReadTitle
            markAllButton.isEnabled = model.canMarkAllRead
            markAllButton.disabledReason = model.markAllReadOffReason
            note.show([.notifications], from: coordinator)
            list.show(
                model.popoverGroups,
                words: NotificationRowView.Words(model: model),
                menuTargetId: coordinator.menus.isOpen ? menuTargetId : nil,
                emptyText: model.popoverEmptyText
            )
        }
        layoutIfChanged([
            model.tab, tabs.tabs.map(\.title), seeAllButton.title, model.filterChips, markAllButton.title, note.note, alertsTab.note.note,
            alertsTab.quietBar.title.text, alertsTab.quietBar.button.title, list.groups, list.emptyLabel.text
        ])
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let width = bounds.width
        let tabH = tabs.intrinsicContentSize.height
        let headMiddle = Self.topPadding + tabH * 0.5
        var x = width - 10 - seeAllButton.intrinsicContentSize.width
        place(seeAllButton, x: x, midY: headMiddle)
        x -= 6 + settingsButton.intrinsicContentSize.width
        place(settingsButton, x: x, midY: headMiddle)
        // Longer words than the English ones take the room up to the buttons.
        let wish = tabs.intrinsicContentSize.width
        let tabsWidth = min(wish <= Self.tabsWidth + 10 ? Self.tabsWidth : wish, x - 18)
        place(tabs, x: 10, y: Self.topPadding, width: tabsWidth, height: tabH)

        var top = Self.topPadding + tabH + 8
        let bottom = bounds.height - Self.bottomPadding
        let alertNoteHeight = alertsTab.note.height(forWidth: width)
        let quietHeight = alertsTab.quietBar.height(forWidth: width)
        place(alertsTab.note, x: 0, y: top, width: width, height: alertNoteHeight)
        let alertsTop = top + alertNoteHeight
        let quietTop = max(alertsTop, bounds.height - quietHeight)
        place(alertsScroll, x: 0, y: alertsTop, width: width, height: max(0, quietTop - alertsTop))
        alertsScroll.fit { alertsTab.height(forWidth: $0) }
        place(alertsTab.quietBar, x: 0, y: quietTop, width: width, height: quietHeight)

        let filterH = BellFilterBarView.barHeight
        let filterEnd = place(filterBar, x: 12, midY: top + filterH * 0.5)
        let markLeft = width - 12 - markAllButton.intrinsicContentSize.width
        if filterEnd + 6 > markLeft {
            // No room beside the filter bar: the button gets a line of its own.
            top += filterH + 4
        }
        place(markAllButton, x: markLeft, midY: top + filterH * 0.5)
        top += filterH + 6
        let noteHeight = note.height(forWidth: width)
        place(note, x: 0, y: top, width: width, height: noteHeight)
        top += noteHeight
        place(listScroll, x: 0, y: top, width: width, height: bottom - top)
        listScroll.fit { list.height(forWidth: $0) }
        // The arrow keys may lead below the end of the visible list.
        if selectedId != model.selectedId {
            selectedId = model.selectedId
            list.layoutSubtreeIfNeeded()
            list.revealSelection()
        }
    }
}

extension NotificationRowView.Words {
    @MainActor
    init(model: NotificationsViewModel) {
        self.init(
            action: model.needsActionTag,
            dismiss: model.dismissTooltip,
            unread: model.store.localizer.string("notifications.category.unread")
        )
    }
}
