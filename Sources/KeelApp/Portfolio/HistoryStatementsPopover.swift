import AppKit
import KeelCore
import KeelUI

/// `Imported Statements`: what each file covers and how many trades it holds, with a button that takes it out again.
@MainActor
final class HistoryStatementsPopover: KeelFlippedView, KeelThemeable {
    static let bodyWidth: CGFloat = 340

    var theme: KeelTheme {
        didSet {
            popoverView.theme = theme
            list.theme = theme
            scroll.applyKeelTheme(theme)
        }
    }

    var onRemove: ((HistoryViewModel.Statement) -> Void)?
    var onClose: (() -> Void)?

    let list: HistoryStatementsListView
    private let scroll = KeelScrollView()
    let popoverView: KeelPopoverView

    init(theme: KeelTheme) {
        self.theme = theme
        list = HistoryStatementsListView(theme: theme)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = list
        popoverView = KeelPopoverView(contentView: scroll, contentInsets: NSEdgeInsets(top: 10, left: 0, bottom: 10, right: 0), theme: theme)
        super.init(frame: .zero)
        addSubview(popoverView)
        popoverView.onCancel = { [weak self] in self?.onClose?() }
        list.onRemove = { [weak self] in self?.onRemove?($0) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ statements: [HistoryViewModel.Statement], localizer: Localizer, at anchor: CGRect, in root: NSView) {
        PageOverlaySupport.attach(self, to: root)
        list.show(statements, localizer: localizer)
        popoverView.setAccessibilityLabel(localizer.string("history.statements.title"))
        let height = min(list.height, 360)
        popoverView.place(
            at: anchor, bodySize: CGSize(width: Self.bodyWidth, height: height + 20), preferredSide: .bottom, alignment: .end,
            bounds: root.bounds.insetBy(dx: 8, dy: 8)
        )
        popoverView.layoutSubtreeIfNeeded()
        scroll.fitDocument { _ in self.list.height }
    }

    override func mouseDown(with event: NSEvent) {
        if !popoverView.frame.contains(convert(event.locationInWindow, from: nil)) { onClose?() }
    }
}

@MainActor
final class HistoryStatementsListView: KeelFlippedView {
    var theme: KeelTheme {
        didSet {
            for button in buttons { button.theme = theme }
            needsDisplay = true
        }
    }

    var onRemove: ((HistoryViewModel.Statement) -> Void)?
    private(set) var buttons: [KeelButton] = []
    private var statements: [HistoryViewModel.Statement] = []
    private var localizer = Localizer.english

    private static let headHeight: CGFloat = 22
    private static let rowHeight: CGFloat = 42

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var height: CGFloat { Self.headHeight + CGFloat(statements.count) * Self.rowHeight }

    func show(_ next: [HistoryViewModel.Statement], localizer: Localizer) {
        guard next != statements || localizer.language != self.localizer.language else { return }
        statements = next
        self.localizer = localizer
        for button in buttons { button.removeFromSuperview() }
        buttons = next.map { statement in
            let button = KeelButton(
                title: localizer.string("history.statements.remove"), role: .destructive, size: .small,
                accessibilityTitle: localizer.format("history.statements.removeOf", statement.period), theme: theme,
                onAction: { [weak self] in self?.onRemove?(statement) }
            )
            addSubview(button)
            return button
        }
        removeAllToolTips()
        needsLayout = true
        needsDisplay = true
    }

    private func rowRect(_ place: Int) -> CGRect {
        CGRect(x: 12, y: Self.headHeight + CGFloat(place) * Self.rowHeight, width: bounds.width - 24, height: Self.rowHeight)
    }

    override func layout() {
        super.layout()
        removeAllToolTips()
        for (place, button) in buttons.enumerated() {
            let row = rowRect(place), size = button.intrinsicContentSize
            button.frame = CGRect(x: row.maxX - size.width, y: row.midY - size.height / 2, width: size.width, height: size.height)
            addToolTip(CGRect(x: row.minX, y: row.minY, width: row.width - size.width - 8, height: row.height), owner: self, userData: nil)
        }
    }

    /// When IBKR made the file, and when it was imported.
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData: UnsafeMutableRawPointer?) -> String {
        let place = Int((point.y - Self.headHeight) / Self.rowHeight)
        return statements.indices.contains(place) ? statements[place].help : ""
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(
            localizer.string("history.statements.title"), in: CGRect(x: 12, y: 0, width: bounds.width - 24, height: 18),
            font: KeelTypography.font(.headline, emphasized: true, tabularDigits: false), color: theme.glassInk, alignment: .left
        )
        for (place, statement) in statements.enumerated() {
            let row = rowRect(place), width = row.width - (buttons[place].intrinsicContentSize.width + 8)
            KeelTypography.drawSingleLine(
                statement.period, in: CGRect(x: row.minX, y: row.minY + 1, width: width, height: 18),
                font: KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true), color: theme.glassInk, alignment: .left
            )
            KeelTypography.drawSingleLine(
                statement.countText, in: CGRect(x: row.minX, y: row.minY + 20, width: width, height: 14),
                font: KeelTypography.font(.subheadline), color: theme.glassSecondaryInk, alignment: .left
            )
        }
    }
}
