import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// The Notifications page (`⇧⌘N`): categories, the list by day, and the notification that is read (`FEATURE-SPEC.md` §7).
@MainActor
public final class NotificationsPageViewController: NSViewController {
    public let store: KeelStore
    let coordinator: AlertsCoordinator
    let pageView: NotificationsPageView

    public var theme: KeelTheme {
        didSet { pageView.theme = theme }
    }

    private var observerToken: UUID?
    private var isShown = false
    private var keyboardLoan = AlertsKeyboardLoan()

    public init(store: KeelStore, theme: KeelTheme = .default, coordinator: AlertsCoordinator? = nil) {
        self.store = store
        self.theme = theme
        let shared = coordinator ?? AlertsCoordinator(store: store)
        self.coordinator = shared
        pageView = NotificationsPageView(coordinator: shared, theme: theme)
        super.init(nibName: nil, bundle: nil)
        shared.listen { [weak self] in self?.refresh() }
        observerToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store else { return false }
            let onShow = !store.isLocked && store.navigation.page == .notifications
            return onShow || (self?.isShown == true)
        }) { [weak self] in
            self?.refresh()
        }
        refresh()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = pageView
    }

    public func stop() {
        observerToken.map(store.removeObserver)
        observerToken = nil
    }

    private func refresh() {
        let isPageShown = store.navigation.page == .notifications
        if isPageShown, !store.isLocked {
            coordinator.notifications.needSparkline()
        } else if isShown {
            coordinator.notifications.releaseSparkline()
        }
        if isPageShown {
            pageView.refresh()
            if !isShown {
                // The arrow keys walk the list as soon as the page is there.
                Task { @MainActor [weak self] in
                    guard let self, self.store.navigation.page == .notifications, self.store.overlays.sheet == nil,
                          self.store.overlays.popover == nil else { return }
                    self.pageView.reclaimKeys()
                }
            }
        }
        let wasLeft = isShown && !isPageShown
        isShown = isPageShown
        if wasLeft {
            keyboardLoan.end(for: pageView, keyboard: coordinator.menus.keyboard)
            coordinator.forgetLevel()
        }
    }
}

/// The three columns. Below 900 points the categories become a pop-up above the list.
@MainActor
final class NotificationsPageView: AlertsSurfaceView {
    private static let categoriesWidth: CGFloat = 200
    private static let listWidth: CGFloat = 340
    private static let narrowListWidth: CGFloat = 300
    private static let headHeight: CGFloat = 40

    private let coordinator: AlertsCoordinator
    private var model: NotificationsViewModel { coordinator.notifications }

    private let ground: NotificationsGround
    let categories: NotificationCategoriesView
    private let categoriesScroll: AlertsScrollColumn
    let categoryButton: KeelPullDownButton
    private let titleLabel: AlertsTextView
    private let countLabel: AlertsTextView
    let markAllButton: KeelButton
    let markAllIconButton: KeelIconButton
    let replayBox: NotificationQuoteView
    let list: NotificationListView
    let listScroll: AlertsScrollColumn
    let reader: NotificationReaderView
    let readerScroll: AlertsScrollColumn
    private var menuTargetId: String?
    private var readerId: String?
    private var selectedId: String?

    init(coordinator: AlertsCoordinator, theme: KeelTheme) {
        self.coordinator = coordinator
        ground = NotificationsGround(theme: theme)
        categories = NotificationCategoriesView(theme: theme)
        categoriesScroll = AlertsScrollColumn(documentView: categories)
        categoryButton = KeelPullDownButton(title: "", size: .small, theme: theme)
        titleLabel = AlertsTextView(size: 13, lineHeight: 16, weight: .bold, theme: theme)
        countLabel = AlertsTextView(size: 12, lineHeight: 16, ink: .muted, theme: theme)
        markAllButton = KeelButton(title: "", size: .small, theme: theme)
        markAllIconButton = KeelIconButton(
            symbolName: "envelope.open",
            accessibilityTitle: "",
            sizeStyle: .regular24,
            isBordered: true,
            theme: theme
        )
        markAllIconButton.symbolPointSize = 11.5
        markAllIconButton.isHidden = true
        replayBox = NotificationQuoteView(style: .guidance, theme: theme)
        list = NotificationListView(metrics: .page, clock: coordinator.store.clock, theme: theme)
        listScroll = AlertsScrollColumn(documentView: list)
        list.attachScrollView(listScroll)
        reader = NotificationReaderView(clock: coordinator.store.clock, theme: theme)
        readerScroll = AlertsScrollColumn(documentView: reader)
        super.init(theme: theme)
        keyboard = coordinator.menus.keyboard
        [ground, categoriesScroll, categoryButton, titleLabel, countLabel, markAllButton, markAllIconButton, replayBox, listScroll,
         readerScroll].forEach(addSubview)
        connect()
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    /// What no control used climbs to the window; `AlertsCoordinator.handleKey` hears it there.
    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) { reclaimKeys() }

    private var isNarrow: Bool { bounds.width > 0 && Double(bounds.width) < NotificationsViewModel.narrowPageWidth }

    private func connect() {
        categories.onChoose = { [weak self] category in
            self?.model.chooseCategory(category)
            self?.reclaimKeys()
        }
        categoryButton.onPress = { [weak self] _ in self?.openCategoryMenu() }
        markAllButton.onAction = { [weak self] in
            self?.run { await $0.notifications.markAllRead() }
            self?.reclaimKeys()
        }
        markAllIconButton.onAction = { [weak self] in
            self?.run { await $0.notifications.markAllRead() }
            self?.reclaimKeys()
        }
        list.onPick = { [weak self] id in
            self?.run { await $0.notifications.select(id) }
            self?.reclaimKeys()
        }
        list.onOpen = { [weak self] id in self?.run { await $0.perform(.primary, on: id) } }
        list.onReplay = { [weak self] id in self?.run { await $0.perform(.replayMoment, on: id) } }
        list.onDismiss = { [weak self] id in
            self?.run { await $0.notifications.delete(id) }
            self?.reclaimKeys()
        }
        list.onOpenMenu = { [weak self] id, point, view in
            self?.menuTargetId = id
            self?.coordinator.openMenu(for: id, at: point, in: view)
        }
        list.onMenuTargetGone = { [weak self] in
            self?.menuTargetId = nil
            self?.coordinator.store.presentContextMenu(nil)
        }
        list.onShowAll = { [weak self] in
            self?.model.chooseCategory(.all)
            self?.reclaimKeys()
        }
        reader.onCommand = { [weak self] command, id in
            guard let self else { return }
            self.run { await $0.perform(command, on: id) }
            self.reclaimKeys()
        }
        reader.onTypeLevel = { [weak self] in self?.model.typeLevel($0) }
        reader.onSaveLevel = { [weak self] in
            self?.run { _ = await $0.notifications.commitLevel() }
            self?.reclaimKeys()
        }
        reader.onCancelLevel = { [weak self] in
            self?.model.cancelMovingLevel()
            self?.reclaimKeys()
        }
    }

    private func run(_ action: @escaping @MainActor (AlertsCoordinator) async -> Void) {
        Task { @MainActor [coordinator] in
            await action(coordinator)
        }
    }

    private func openCategoryMenu() {
        coordinator.menus.open(model.categories.map { category in
            .item(title: category.menuTitle, isChecked: category.isSelected) { [weak self] in
                self?.model.chooseCategory(category.id)
            }
        }, under: categoryButton)
    }

    // MARK: Contents

    func refresh() {
        let model = model
        categories.show(model.categories, heading: model.tabTitle(.notifications))
        titleLabel.text = model.pageTitle
        categoryButton.title = model.pageTitle
        categoryButton.setAccessibilityLabel(model.pageTitle)
        countLabel.text = model.pageCountText
        markAllButton.title = model.markAllReadTitle
        markAllButton.isEnabled = model.canMarkAllRead
        markAllButton.disabledReason = model.markAllReadOffReason
        markAllIconButton.accessibilityTitle = model.markAllReadTitle
        markAllIconButton.isEnabled = model.canMarkAllRead
        markAllIconButton.toolTip = model.canMarkAllRead
            ? model.markAllReadTitle
            : (model.markAllReadOffReason.map { "\(model.markAllReadTitle)\n\($0)" } ?? model.markAllReadTitle)
        replayBox.text = model.replayText ?? ""
        replayBox.isHidden = model.replayText == nil
        list.show(
            model.pageGroups,
            words: NotificationRowView.Words(model: model),
            menuTargetId: coordinator.menus.isOpen ? menuTargetId : nil,
            emptyText: model.pageEmptyText,
            showAllTitle: model.showAllTitle
        )
        setAccessibilityLabel(model.tabTitle(.notifications))
        refreshReader()
        layoutIfChanged([
            categories.rows.map(\.item), model.tabTitle(.notifications), model.pageTitle, model.pageCountText,
            model.markAllReadTitle, model.replayText, list.groups, model.pageEmptyText, model.showAllTitle,
            reader.reader, model.isPopoverOpen ? nil : model.levelEditor, model.readerFooter
        ])
    }

    private func refreshReader() {
        let width = NotificationReaderView.contentWidth(forWidth: readerColumnWidth)
        reader.show(model.reader(width: Double(width)), model: model)
        readerWidth = width
    }

    /// The width the small chart of the reading column was made for.
    private var readerWidth: CGFloat = 0

    // MARK: Layout

    private var categoriesColumnWidth: CGFloat { isNarrow ? 0 : Self.categoriesWidth }
    private var listColumnWidth: CGFloat {
        guard isNarrow else { return Self.listWidth }
        if bounds.width > 0, bounds.width < 520 {
            return min(Self.narrowListWidth, max(190, (bounds.width * 0.48).rounded()))
        }
        return Self.narrowListWidth
    }
    private var readerColumnWidth: CGFloat { max(0, bounds.width - categoriesColumnWidth - listColumnWidth) }

    override func layout() {
        super.layout()
        let height = bounds.height
        categoriesScroll.isHidden = isNarrow
        categoryButton.isHidden = !isNarrow
        titleLabel.isHidden = isNarrow
        countLabel.isHidden = isNarrow

        ground.frame = bounds
        ground.columnEnds = (isNarrow ? [] : [categoriesColumnWidth]) + [categoriesColumnWidth + listColumnWidth]
        place(categoriesScroll, x: 0, y: 0, width: categoriesColumnWidth, height: height)
        categoriesScroll.fit { _ in categories.height }

        let listLeft = categoriesColumnWidth
        let middle = Self.headHeight * 0.5
        let rowLeft = listLeft + 12
        let rowRight = listLeft + listColumnWidth - 12
        let gap: CGFloat = 6
        let markWidth = markAllButton.intrinsicContentSize.width
        let categoryWidth = categoryButton.intrinsicContentSize.width
        let useCompactMarkAll = isNarrow && (rowLeft + categoryWidth + gap + markWidth > rowRight)
        markAllButton.isHidden = useCompactMarkAll
        markAllIconButton.isHidden = !useCompactMarkAll

        let trailingLeft: CGFloat
        if useCompactMarkAll {
            let iconWidth = markAllIconButton.intrinsicContentSize.width
            trailingLeft = rowRight - iconWidth
            place(markAllIconButton, x: trailingLeft, midY: middle)
        } else {
            trailingLeft = rowRight - markWidth
            place(markAllButton, x: trailingLeft, midY: middle)
        }

        var x = rowLeft
        if isNarrow {
            place(categoryButton, x: x, midY: middle, width: min(categoryWidth, max(0, trailingLeft - x - gap)))
        } else {
            let titleWidth = min(titleLabel.fittingWidth, trailingLeft - x - gap)
            x = place(titleLabel, x: x, midY: middle, width: titleWidth) + gap
            place(countLabel, x: x, midY: middle, width: min(countLabel.fittingWidth, max(0, trailingLeft - x - gap)))
        }

        var top = Self.headHeight
        if !replayBox.isHidden {
            let width = listColumnWidth - 24
            let boxHeight = replayBox.height(forWidth: width)
            place(replayBox, x: listLeft + 12, y: top, width: width, height: boxHeight)
            top += boxHeight + 6
        }
        // The line between the columns stays free.
        place(listScroll, x: listLeft, y: top, width: listColumnWidth - 1, height: height - top)
        listScroll.fit { list.height(forWidth: $0) }

        place(readerScroll, x: listLeft + listColumnWidth, y: 0, width: readerColumnWidth, height: height)
        if readerWidth != NotificationReaderView.contentWidth(forWidth: readerColumnWidth) {
            refreshReader()
        }
        readerScroll.fit { reader.height(forWidth: $0) }
        if readerId != reader.reader?.id {
            readerId = reader.reader?.id
            reader.scroll(.zero)
        }
        revealSelection()
    }

    /// The arrow keys may lead below the end of the visible list.
    private func revealSelection() {
        let selected = model.shownId
        guard selected != selectedId else { return }
        selectedId = selected
        list.layoutSubtreeIfNeeded()
        list.revealSelection()
    }

}

/// The ground of the page with a line at the end of each column but the last.
private final class NotificationsGround: KeelGroundView, KeelThemeable {
    var theme: KeelTheme { didSet { needsDisplay = true } }
    var columnEnds: [CGFloat] = [] { didSet { if columnEnds != oldValue { needsDisplay = true } } }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Programmatic AppKit only") }

    override var ground: NSColor { theme.background }
    override var lines: [KeelGroundLine] {
        columnEnds.map { KeelGroundLine(CGRect(x: $0 - 1, y: 0, width: 1, height: bounds.height), theme.line) }
    }
}

// MARK: - Categories

/// The left column: Needs Action first, then All and Unread, then the kinds, each with its count.
@MainActor
final class NotificationCategoriesView: AlertsSurfaceView {
    private static let headingHeight: CGFloat = 40
    private static let kindsGap: CGFloat = 12

    var onChoose: ((NotificationPageCategory) -> Void)?
    private let headingLabel: AlertsTextView
    private(set) var rows: [NotificationCategoryRowView] = []

    override init(theme: KeelTheme) {
        headingLabel = AlertsTextView(size: 15, lineHeight: 20, weight: .bold, theme: theme)
        super.init(theme: theme)
        addSubview(headingLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    func show(_ items: [NotificationCategoryRow], heading: String) {
        headingLabel.text = heading
        setAccessibilityLabel(heading)
        while rows.count < items.count {
            let row = NotificationCategoryRowView(theme: theme)
            row.onPress = { [weak self] in self?.onChoose?($0) }
            addSubview(row)
            rows.append(row)
        }
        for (row, item) in zip(rows, items) {
            row.item = item
        }
        needsLayout = true
    }

    private func isFirstKind(_ index: Int) -> Bool {
        guard rows.indices.contains(index), case .kind = rows[index].item?.id else { return false }
        guard index > 0, case .kind = rows[index - 1].item?.id else { return true }
        return false
    }

    var height: CGFloat {
        let gap = rows.indices.contains(where: isFirstKind) ? Self.kindsGap : 0
        return Self.headingHeight + CGFloat(rows.count) * NotificationCategoryRowView.height + gap + 8
    }

    override func layout() {
        super.layout()
        place(headingLabel, x: 16, y: 12, width: bounds.width - 32, height: 20)
        var top = Self.headingHeight
        for (index, row) in rows.enumerated() {
            if isFirstKind(index) { top += Self.kindsGap }
            place(row, x: 8, y: top, width: bounds.width - 16, height: NotificationCategoryRowView.height)
            top += NotificationCategoryRowView.height
        }
    }
}

@MainActor
final class NotificationCategoryRowView: AlertsSurfaceView {
    static let height: CGFloat = KeelMetrics.tableRowHeight

    var onPress: ((NotificationPageCategory) -> Void)?
    private var isHovered = false { didSet { needsDisplay = true } }

    var item: NotificationCategoryRow? {
        didSet {
            guard item != oldValue, let item else { return }
            setAccessibilityLabel(item.countText.isEmpty ? item.title : [item.title, item.countText].spokenList())
            setAccessibilitySelected(item.isSelected)
            needsDisplay = true
        }
    }

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    func press() {
        if let item { onPress?(item.id) }
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }
    override func mouseDown(with event: NSEvent) { press() }

    override func draw(_ dirtyRect: NSRect) {
        guard let item else { return }
        if item.isSelected {
            KeelDrawing.fillRoundedRect(bounds, radius: 7, color: theme.selectedRowOverlay)
        } else if isHovered {
            KeelDrawing.fillRoundedRect(bounds, radius: 7, color: theme.hoverOverlay)
        }
        let countFont = KeelTypography.systemFont(ofSize: 12, weight: item.isUrgent ? .semibold : .regular, tabularDigits: true)
        let countWidth = item.countText.isEmpty ? 0 : KeelTypography.measureSingleLine(item.countText, font: countFont).width + 1
        KeelTypography.drawSingleLine(
            item.title,
            in: CGRect(x: 10, y: 0, width: max(0, bounds.width - 20 - countWidth - 8), height: bounds.height),
            font: KeelTypography.systemFont(ofSize: 13, weight: item.isSelected ? .semibold : .regular),
            color: theme.text,
            alignment: .left
        )
        KeelTypography.drawSingleLine(
            item.countText,
            in: CGRect(x: bounds.width - 10 - countWidth, y: 0, width: countWidth, height: bounds.height),
            font: countFont,
            color: item.isUrgent ? theme.danger : theme.muted,
            alignment: .right
        )
    }
}
