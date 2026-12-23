import AppKit
import KeelCore
import KeelUI

/// `Activity` tab of the details pane (`PLAN.md` A04, `detail.html`, `trade-activity-dark.png`): orders, fills, cancels,
/// alerts and notices of the symbol by trade date. A time goes back to that moment.
@MainActor
public final class SymbolActivityView: KeelFlippedView, KeelThemeable {
    static let rowMenuId = "detail.activity"

    public var viewModel: TradeActivityViewModel? {
        didSet {
            guard oldValue != viewModel else { return }
            rebuild()
        }
    }

    public var localizer: Localizer {
        didSet { rebuild() }
    }

    public var theme: KeelTheme {
        didSet {
            list.theme = theme
            emptyState.theme = theme
            rebuild()
        }
    }

    public var onSelectRow: ((TradeActivityRowViewModel) -> Void)?
    public var onOpenRow: ((TradeActivityRowViewModel) -> Void)?
    public var onReplayRow: ((TradeActivityRowViewModel) -> Void)?
    public var onRowMenu: ((_ row: TradeActivityRowViewModel, _ anchor: CGRect) -> Void)?
    public var onEmptyAction: (() -> Void)?

    let list: PageRowList
    let emptyState: ActivityEmptyStateView

    static let rowLeading: CGFloat = 17
    private static let timeWidth: CGFloat = 62

    init(localizer: Localizer, theme: KeelTheme = .default) {
        self.localizer = localizer
        self.theme = theme
        self.list = PageRowList(accessibilityLabel: localizer.string("detail.tab.activity"), theme: theme)
        self.emptyState = ActivityEmptyStateView(theme: theme)
        super.init(frame: .zero)
        addSubview(list)
        addSubview(emptyState)
        list.onPress = { [weak self] id, x in self?.press(rowId: id, leadingX: x) }
        list.onOpen = { [weak self] id in
            if let self, let row = self.row(id: id) { self.onOpenRow?(row) }
        }
        list.onMenu = { [weak self] id, rect in
            guard let self, let row = self.row(id: id) else { return }
            self.onRowMenu?(row, self.convert(rect, from: self.list))
        }
        list.onWalk = { [weak self] step in self?.walk(step) }
        emptyState.onAction = { [weak self] in self?.onEmptyAction?() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var allRows: [TradeActivityRowViewModel] {
        (viewModel?.dayGroups ?? []).flatMap(\.rows)
    }

    func row(id: String) -> TradeActivityRowViewModel? {
        allRows.first { $0.id == id }
    }

    // MARK: - Actions

    /// A click on the time, or on `Replay This Moment` in the selected row, goes back to that moment; elsewhere it selects.
    private func press(rowId: String, leadingX: CGFloat) {
        guard let row = row(id: rowId) else { return }
        let isOnTime = leadingX >= Self.rowLeading && leadingX <= Self.rowLeading + Self.timeWidth
        let isOnLink = row.isSelected && replayLinkRange(for: row, inWidth: list.rowWidth)?.contains(leadingX) == true
        if row.canReplayMoment && (isOnTime || isOnLink) {
            onReplayRow?(row)
        } else {
            onSelectRow?(row)
        }
    }

    func walk(_ step: Int) {
        let rows = allRows
        guard !rows.isEmpty else { return }
        let current = rows.firstIndex(where: \.isSelected)
        let next = min(rows.count - 1, max(0, (current ?? (step > 0 ? -1 : rows.count)) + step))
        guard next != current else { return }
        onSelectRow?(rows[next])
        list.scrollToSelection()
    }

    // MARK: - Rows

    private var isNarrow: Bool { bounds.width < 420 }

    private func rebuild() {
        list.listLabel = localizer.string("detail.tab.activity")
        var items: [PageRowList.Item] = []
        for group in viewModel?.dayGroups ?? [] {
            items.append(PageSectionHeading.item(id: group.id, title: group.title))
            items += group.rows.map { activityItem($0) }
        }
        list.items = items
        emptyState.update(
            message: viewModel?.emptyMessage ?? "",
            actionTitle: viewModel?.emptyActionTitle,
            isEnabled: viewModel?.isEmptyActionEnabled ?? true,
            disabledReason: viewModel?.emptyActionDisabledReason
        )
        emptyState.isHidden = viewModel?.emptyMessage == nil
        list.isHidden = !emptyState.isHidden
        needsLayout = true
        needsDisplay = true
    }

    func sourceWidth(for row: TradeActivityRowViewModel) -> CGFloat {
        guard !isNarrow else { return 0 }
        return min(110, ceil(KeelTypography.measureSingleLine(row.sourceLabel, font: KeelTypography.font(.callout)).width) + 1)
    }

    /// Where `Replay This Moment` stands in the selected row, from the leading edge.
    func replayLinkRange(for row: TradeActivityRowViewModel, inWidth rowWidth: CGFloat) -> ClosedRange<CGFloat>? {
        guard row.isSelected, row.canReplayMoment else { return nil }
        let title = localizer.string("replayBar.replayThisMoment")
        let width = ceil(KeelTypography.measureSingleLine(title, font: KeelTypography.font(.callout)).width) + 1
        let source = sourceWidth(for: row)
        let end = rowWidth - Self.rowLeading - (source > 0 ? source + 6 : 0)
        return (end - width)...end
    }

    private func activityItem(_ activity: TradeActivityRowViewModel) -> PageRowList.Item {
        let replayTitle = localizer.string("replayBar.replayThisMoment")
        // IB Gateway gives no time for a working order, so none is shown.
        let time = activity.kind == .order ? "" : activity.timeLabel
        let source = sourceWidth(for: activity)
        return PageRowList.Item(
            id: activity.id,
            height: 28,
            highlight: .row,
            isSelected: activity.isSelected,
            toolTip: activity.tooltip,
            label: [time, activity.kindWord, activity.summaryText, activity.sourceLabel].filter { !$0.isEmpty }.joined(separator: ", "),
            isPressable: true
        ) { [weak self] row in
            guard let self else { return }
            let callout = KeelTypography.font(.callout)
            let timeBox = row.box(x: Self.rowLeading, width: Self.timeWidth)
            let isOverTime = activity.canReplayMoment && row.pointer.map { row.place.mirrored(timeBox).contains($0) } ?? false
            let timeInk = isOverTime && !row.isOnTint ? row.theme.accent : row.secondaryInk
            row.place.draw(time, in: timeBox, font: callout, color: timeInk)
            if isOverTime {
                let width = KeelTypography.measureSingleLine(time, font: callout).width
                timeInk.setFill()
                row.place.mirrored(row.box(x: Self.rowLeading, y: 21, width: width, height: 1)).fill()
            }

            let tag = KeelTagModel(text: activity.kindWord, tone: .neutral)
            let tagSize = KeelTagView.measuredSize(for: tag)
            let tagX = Self.rowLeading + Self.timeWidth + 6
            KeelTagView.draw(
                model: tag,
                in: row.place.mirrored(row.box(x: tagX, y: (row.frame.height - tagSize.height) * 0.5, width: tagSize.width, height: tagSize.height)),
                theme: row.theme,
                isOnFocusedSelectedRow: row.isOnTint
            )

            var textEnd = row.frame.width - Self.rowLeading
            if source > 0 {
                row.place.draw(activity.sourceLabel, in: row.box(x: textEnd - source, width: source), font: callout, color: row.secondaryInk, atEnd: true)
                textEnd -= source + 6
            }
            if let link = self.replayLinkRange(for: activity, inWidth: row.frame.width) {
                row.place.draw(
                    replayTitle,
                    in: row.box(x: link.lowerBound, width: link.upperBound - link.lowerBound),
                    font: callout,
                    color: row.isOnTint ? row.theme.onTint : row.theme.accent
                )
                textEnd = link.lowerBound - 6
            }
            let textX = tagX + tagSize.width + 6
            row.place.draw(
                activity.summaryText,
                in: row.box(x: textX, width: max(0, textEnd - textX)),
                font: KeelTypography.font(.body),
                color: row.ink
            )
        }
    }

    // MARK: - Layout and Drawing

    override public func layout() {
        super.layout()
        if list.frame.size != bounds.size {
            list.frame = bounds
            rebuild()
        }
        emptyState.frame = bounds
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
    }
}

/// A sentence and one button in the middle of the pane while nothing has happened in the symbol yet (`.empty`).
@MainActor
final class ActivityEmptyStateView: KeelFlippedView, KeelThemeable {
    let actionButton: KeelButton
    private let messageLabel = PageLabelView(alignment: .center)

    var theme: KeelTheme {
        didSet {
            actionButton.theme = theme
            messageLabel.color = theme.muted
            needsDisplay = true
        }
    }

    var onAction: (() -> Void)?

    init(theme: KeelTheme) {
        self.theme = theme
        self.actionButton = KeelButton(title: "", size: .small, theme: theme)
        super.init(frame: .zero)
        messageLabel.color = theme.muted
        addSubview(messageLabel)
        addSubview(actionButton)
        actionButton.onAction = { [weak self] in self?.onAction?() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func update(message: String, actionTitle: String?, isEnabled: Bool, disabledReason: String?) {
        messageLabel.text = message
        actionButton.title = actionTitle ?? ""
        actionButton.isHidden = actionTitle == nil
        actionButton.isEnabled = isEnabled
        actionButton.disabledReason = disabledReason
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let button = actionButton.intrinsicContentSize
        let top = max(8, (bounds.height - 20 - 10 - button.height) * 0.5)
        messageLabel.frame = CGRect(x: 14, y: top, width: max(0, bounds.width - 28), height: 20)
        actionButton.frame = CGRect(x: (bounds.width - button.width) * 0.5, y: top + 30, width: button.width, height: button.height)
    }
}
