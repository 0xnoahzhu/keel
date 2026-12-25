import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The popover of the toolbar's bell, `380 × 540` on glass: `Notifications` with its filter chips, and `Alerts`
/// (`FEATURE-SPEC.md` §1 and §7).
@MainActor
public final class BellPopoverController: NSViewController {
    public static let preferredBodySize = CGSize(width: 380, height: 540)

    public let store: KeelStore
    public let popoverView: KeelPopoverView
    let coordinator: AlertsCoordinator
    let bodyView: BellPopoverBodyView

    public var theme: KeelTheme {
        didSet {
            hostView.theme = theme
            popoverView.theme = theme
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

/// The contents of the popover: the tabs with the gear and `See All`, then the list of the chosen tab.
@MainActor
final class BellPopoverBodyView: AlertsSurfaceView, KeelKeyboardFirst {
    var firstForKeyboard: NSView? { self }

    private static let tabsWidth: CGFloat = 200
    private static let topPadding: CGFloat = 10
    private static let bottomPadding: CGFloat = 8

    private let coordinator: AlertsCoordinator
    private var model: NotificationsViewModel { coordinator.notifications }

    let tabs: KeelTabBar
    let settingsButton: KeelIconButton
    let seeAllButton: KeelButton
    private(set) var chips: [KeelChip] = []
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
        tabs = KeelTabBar(tabs: [], style: .toolbarGlass, equalWidths: true, theme: theme)
        settingsButton = KeelIconButton(symbolName: "gearshape", accessibilityTitle: "", sizeStyle: .compact20, isBordered: true, theme: theme)
        seeAllButton = KeelButton(title: "", size: .small, theme: theme)
        markAllButton = KeelButton(title: "", role: .plain, size: .mini, theme: theme)
        note = AlertsNoteStripView(insets: NSEdgeInsets(top: 2, left: 10, bottom: 6, right: 10), theme: theme)
        list = NotificationListView(metrics: .popover, theme: theme)
        listScroll = AlertsScrollColumn(documentView: list)
        alertsTab = AlertsTabView(coordinator: coordinator, theme: theme)
        alertsScroll = AlertsScrollColumn(documentView: alertsTab)
        super.init(theme: theme)
        keyboard = coordinator.menus.keyboard
        [tabs, settingsButton, seeAllButton, markAllButton, note, listScroll, alertsScroll, alertsTab.note, alertsTab.quietBar].forEach(addSubview)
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
        markAllButton.isHidden = showsAlerts
        note.isHidden = showsAlerts
        alertsScroll.isHidden = !showsAlerts
        alertsTab.note.isHidden = !showsAlerts
        alertsTab.quietBar.isHidden = !showsAlerts
        showChips(model.filterChips, isHidden: showsAlerts)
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

    private func showChips(_ items: [NotificationFilterChip], isHidden: Bool) {
        while chips.count < items.count {
            let chip = KeelChip(title: "", showsRemoveButton: false, theme: theme)
            addSubview(chip)
            chips.append(chip)
        }
        for (chip, item) in zip(chips, items) {
            chip.title = item.title
            chip.isSelected = item.isSelected
            chip.isHidden = isHidden
            chip.onSelect = { [weak self] in
                self?.model.chooseFilter(item.id)
                self?.reclaimKeys()
            }
        }
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let width = bounds.width
        let headMiddle = Self.topPadding + 14
        var x = width - 10 - seeAllButton.intrinsicContentSize.width
        place(seeAllButton, x: x, midY: headMiddle)
        x -= 6 + settingsButton.intrinsicContentSize.width
        place(settingsButton, x: x, midY: headMiddle)
        // Longer words than the English ones take the room up to the buttons.
        let wish = tabs.intrinsicContentSize.width
        let tabsWidth = min(wish <= Self.tabsWidth + 10 ? Self.tabsWidth : wish, x - 18)
        place(tabs, x: 10, y: Self.topPadding, width: tabsWidth, height: 28)

        var top = Self.topPadding + 28 + 8
        let bottom = bounds.height - Self.bottomPadding
        let alertNoteHeight = alertsTab.note.height(forWidth: width)
        let quietHeight = alertsTab.quietBar.height(forWidth: width)
        place(alertsTab.note, x: 0, y: top, width: width, height: alertNoteHeight)
        let alertsTop = top + alertNoteHeight
        let quietTop = max(alertsTop, bounds.height - quietHeight)
        place(alertsScroll, x: 0, y: alertsTop, width: width, height: max(0, quietTop - alertsTop))
        alertsScroll.fit { alertsTab.height(forWidth: $0) }
        place(alertsTab.quietBar, x: 0, y: quietTop, width: width, height: quietHeight)

        x = 12
        var chipsEnd = x
        for chip in chips {
            chipsEnd = place(chip, x: x, midY: top + 11)
            x = chipsEnd + 6
        }
        let markLeft = width - 12 - markAllButton.intrinsicContentSize.width
        if chipsEnd > markLeft {
            // No room beside the chips: the button gets a line of its own.
            top += 22 + 4
        }
        place(markAllButton, x: markLeft, midY: top + 11)
        top += 22 + 6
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
