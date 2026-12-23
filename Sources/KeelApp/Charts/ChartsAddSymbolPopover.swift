import AppKit
import KeelCore
import KeelUI

/// `Add Symbol` of the Charts page (`grid.html` `gr-pop`): a search field, up to seven symbols found and the room left in
/// the set. Return or a click adds; the field stays open for the next symbol.
@MainActor
final class ChartsAddSymbolPopover: KeelFlippedView, KeelThemeable {
    static let bodyWidth: CGFloat = 320

    var viewModel: ChartsAddSymbolPopoverViewModel {
        didSet {
            guard oldValue != viewModel else { return }
            if searchField.text != viewModel.query { searchField.text = viewModel.query }
            applyViewModel()
        }
    }

    var localizer: Localizer {
        didSet { applyViewModel() }
    }

    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            popoverView.theme = theme
            searchField.theme = theme
            resultsView.theme = theme
            footerLabel.color = theme.glassSecondaryInk
            footerLabel.alignment = theme.layoutDirection == .rightToLeft ? .right : .left
        }
    }

    var onQuery: ((String) -> Void)?
    /// Adds this symbol, or the highlighted one when nil (Return).
    var onAdd: ((String?) -> Void)?
    var onHighlight: ((Int) -> Void)?
    var onMoveHighlight: ((Int) -> Void)?
    /// A click outside. Escape is answered by the store, which closes one layer at a time.
    var onClose: (() -> Void)?

    let popoverView: KeelPopoverView
    let searchField: KeelSearchField
    let resultsView: ChartsSymbolResultsView
    let footerLabel = PageLabelView(font: KeelTypography.systemFont(ofSize: 11))
    private let contentView = KeelFlippedView()
    private var keyMonitor: Any?

    init(viewModel: ChartsAddSymbolPopoverViewModel, localizer: Localizer, theme: KeelTheme) {
        self.viewModel = viewModel
        self.localizer = localizer
        self.theme = theme
        self.searchField = KeelSearchField(
            text: viewModel.query,
            placeholder: localizer.string("chartsPage.searchPlaceholder"),
            accessibilityLabel: localizer.string("chartsPage.searchPlaceholder"),
            theme: theme
        )
        self.resultsView = ChartsSymbolResultsView(theme: theme)
        self.popoverView = KeelPopoverView(
            contentView: contentView,
            contentInsets: NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        for sub in [searchField, resultsView, footerLabel] as [NSView] { contentView.addSubview(sub) }
        addSubview(popoverView)
        searchField.onTextChanged = { [weak self] text in self?.onQuery?(text) }
        searchField.onSubmit = { [weak self] _ in self?.onAdd?(nil) }
        resultsView.onAdd = { [weak self] symbol in self?.onAdd?(symbol) }
        resultsView.onHighlight = { [weak self] index in self?.onHighlight?(index) }
        applyViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func applyViewModel() {
        resultsView.candidates = viewModel.candidates
        if let status = viewModel.statusText {
            resultsView.message = status
        } else if viewModel.hasNoMatches {
            resultsView.message = localizer.string("chartsPage.searchNone")
        } else {
            resultsView.message = viewModel.candidates.isEmpty ? localizer.string("chartsPage.searchHint") : nil
        }
        footerLabel.text = viewModel.footerText
        footerLabel.color = theme.glassSecondaryInk
        footerLabel.alignment = theme.layoutDirection == .rightToLeft ? .right : .left
        popoverView.setAccessibilityLabel(localizer.string("chartsPage.addSymbol"))
        needsLayout = true
    }

    private var bodyHeight: CGFloat {
        10 + 28 + 8 + resultsView.preferredHeight(forWidth: Self.bodyWidth - 20) + 8 + 14 + 10
    }

    /// Places the card below `anchor` (the Add Symbol button), its end at the end of the button.
    func place(at anchor: CGRect, within containerBounds: CGRect) {
        frame = containerBounds
        popoverView.place(
            at: anchor,
            bodySize: CGSize(width: Self.bodyWidth, height: bodyHeight),
            preferredSide: .bottom,
            alignment: .end,
            bounds: containerBounds.insetBy(dx: 8, dy: 8)
        )
        popoverView.layoutSubtreeIfNeeded()
        let width = Self.bodyWidth - 20
        let results = resultsView.preferredHeight(forWidth: width)
        searchField.frame = CGRect(x: 0, y: 0, width: width, height: 28)
        resultsView.frame = CGRect(x: 0, y: 36, width: width, height: results)
        footerLabel.frame = CGRect(x: 4, y: 36 + results + 8, width: width - 8, height: 14)
    }

    override func mouseDown(with event: NSEvent) {
        if !popoverView.frame.contains(convert(event.locationInWindow, from: nil)) {
            onClose?()
        }
    }

    // MARK: - Keyboard

    /// The field has the keyboard while the popover is open; Up and Down belong to the list below it.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        guard let window else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            switch event.keyCode {
            case 125: self.onMoveHighlight?(1)
            case 126: self.onMoveHighlight?(-1)
            default: return event
            }
            return nil
        }
        if let input = searchField.subviews.first(where: { $0 is NSTextField }) {
            window.makeFirstResponder(input)
        }
    }
}

/// The symbols found: symbol, name, kind and a check for those the set already has.
@MainActor
final class ChartsSymbolResultsView: KeelFlippedView, KeelThemeable {
    static let rowHeight: CGFloat = 28

    var candidates: [ChartsAddSymbolCandidateViewModel] = [] {
        didSet { needsDisplay = true }
    }

    /// Shown in place of the rows.
    var message: String? {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onAdd: ((String) -> Void)?
    var onHighlight: ((Int) -> Void)?
    private var trackingAreaRef: NSTrackingArea?
    private static let messageFont = KeelTypography.systemFont(ofSize: 12)

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.list)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        guard let message else { return CGFloat(candidates.count) * Self.rowHeight }
        return max(Self.rowHeight, messageHeight(message, width: width) + 12)
    }

    private func messageHeight(_ message: String, width: CGFloat) -> CGFloat {
        ceil((message as NSString).boundingRect(
            with: NSSize(width: width - 14, height: 200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: Self.messageFont]
        ).height)
    }

    func frame(ofRow index: Int) -> CGRect {
        CGRect(x: 0, y: CGFloat(index) * Self.rowHeight, width: bounds.width, height: Self.rowHeight)
    }

    private func rowIndex(at point: CGPoint) -> Int? {
        candidates.indices.first { frame(ofRow: $0).contains(point) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        guard let index = rowIndex(at: convert(event.locationInWindow, from: nil)) else {
            toolTip = nil
            return
        }
        toolTip = candidates[index].tooltip
        if !candidates[index].isHighlighted { onHighlight?(index) }
    }

    override func mouseDown(with event: NSEvent) {
        press(at: convert(event.locationInWindow, from: nil))
    }

    func press(at point: CGPoint) {
        if let index = rowIndex(at: point), !candidates[index].isAlreadyInSet {
            onAdd?(candidates[index].symbol)
        }
    }

    override func accessibilityChildren() -> [Any]? {
        if let message {
            return [PageAccessibilityElement.make(label: message, rect: bounds, in: self)]
        }
        return candidates.enumerated().map { index, item in
            let add: @MainActor () -> Void = { [weak self] in
                if !item.isAlreadyInSet { self?.onAdd?(item.symbol) }
            }
            return PageAccessibilityElement.make(
                label: "\(item.symbol), \(item.name), \(item.kindLabel)",
                value: item.tooltip,
                rect: frame(ofRow: index),
                in: self,
                isSelected: item.isHighlighted,
                onPress: add
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let message {
            _ = KeelTypography.drawWrapped(
                message,
                in: bounds.insetBy(dx: 7, dy: 6),
                style: .callout,
                color: theme.glassSecondaryInk,
                alignment: theme.layoutDirection == .rightToLeft ? .right : .left
            )
            return
        }
        for (index, item) in candidates.enumerated() { drawRow(item, in: frame(ofRow: index)) }
    }

    private func drawRow(_ item: ChartsAddSymbolCandidateViewModel, in box: CGRect) {
        let alpha: CGFloat = item.isAlreadyInSet ? 0.55 : 1
        if item.isHighlighted {
            KeelDrawing.fillRoundedRect(box, radius: 5, color: theme.tint.withAlphaComponent(alpha))
        }
        let ink = (item.isHighlighted ? theme.onTint : theme.glassInk).withAlphaComponent(alpha)
        let quietInk = (item.isHighlighted ? theme.onTint : theme.glassSecondaryInk).withAlphaComponent(alpha)
        var row = TileRow(box: box.insetBy(dx: 7, dy: 0), theme: theme)
        if item.isAlreadyInSet {
            let mark = CGRect(
                x: theme.layoutDirection == .rightToLeft ? box.minX + 7 : box.maxX - 7 - 12,
                y: box.midY - 6,
                width: 12,
                height: 12
            )
            KeelDrawing.drawSymbol(named: "checkmark", in: mark, pointSize: 10, color: ink)
            row.skipTrailing(12 + 8)
        }
        row.trailing(item.kindLabel, font: KeelTypography.systemFont(ofSize: 11), color: quietInk, gap: 8)
        let symbolFont = KeelTypography.systemFont(ofSize: 13, weight: .bold)
        let symbolWidth = ceil(KeelTypography.measureSingleLine(item.symbol, font: symbolFont).width)
        row.leading(item.symbol, font: symbolFont, color: ink, gap: max(8, 46 - symbolWidth + 8))
        row.leading(item.name, font: KeelTypography.systemFont(ofSize: 13), color: ink)
    }
}
