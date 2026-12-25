import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The search for a symbol (`PLAN.md` A120): a field, and below it what IBKR found or what Keel suggests. The market strip and the lock
/// screen's stocks open it at their button; the price condition of an order shows its rows below its own field.
@MainActor
public final class SymbolSearchPopoverContentView: KeelFlippedView, KeelThemeable {
    public let viewModel: SymbolSearchViewModel

    public var theme: KeelTheme {
        didSet {
            searchField.theme = theme
            resultsView.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onUserActivity: (() -> Void)?

    public let searchField: KeelSearchField
    private let scrollView = KeelScrollView()
    private let resultsView: SymbolSearchRowsView
    private var shownHighlight: String?

    public init(viewModel: SymbolSearchViewModel, theme: KeelTheme = .default) {
        self.viewModel = viewModel
        self.theme = theme
        self.searchField = KeelSearchField(
            text: viewModel.typedText,
            placeholder: viewModel.placeholder,
            accessibilityLabel: viewModel.placeholder,
            surfaceStyle: .content,
            theme: theme
        )
        self.resultsView = SymbolSearchRowsView(theme: theme)
        super.init(frame: .zero)

        searchField.onTextChanged = { [weak self] text in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.type(text)
        }
        searchField.onSubmit = { [weak self] _ in
            guard let self else { return }
            self.onUserActivity?()
            let viewModel = self.viewModel
            viewModel.store.keyAnswers.answer { _ = await viewModel.handleKey(KeyInputEvent(key: .return)) }
        }
        searchField.onMoveInResults = { [weak self] step in
            guard let viewModel = self?.viewModel else { return true }
            viewModel.store.keyAnswers.answer {
                _ = await viewModel.handleKey(KeyInputEvent(key: step > 0 ? .arrowDown : .arrowUp))
            }
            return true
        }
        searchField.cancelsAtOnce = true
        searchField.onCancel = { [weak self] in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.close()
        }

        resultsView.onHoverSymbol = { [weak self] sym in
            self?.viewModel.pointAt(sym)
        }
        resultsView.onPickSymbol = { [weak self] sym in
            guard let self else { return }
            self.onUserActivity?()
            Task { @MainActor in
                await self.viewModel.add(sym)
            }
        }

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = resultsView

        addSubview(searchField)
        addSubview(scrollView)
        reloadFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func reloadFromViewModel() {
        if searchField.text != viewModel.typedText {
            searchField.text = viewModel.typedText
        }
        searchField.placeholder = viewModel.placeholder
        resultsView.state = viewModel.state
        needsLayout = true
        needsDisplay = true
        // An arrow key can lead to a row that is scrolled away. Prices come here too: they leave the list where the wheel has put it.
        let rows = resultsView.state.rows, index = rows.firstIndex(where: \.isHighlighted)
        let highlight = index.map { rows[$0].symbol }
        defer { shownHighlight = highlight }
        if let index, highlight != shownHighlight {
            layoutSubtreeIfNeeded()
            resultsView.scrollToVisible(resultsView.rowRect(index))
        }
    }

    public var preferredBodySize: CGSize {
        let searchH = KeelMetrics.searchFieldSidebarHeight
        return CGSize(width: CGFloat(SymbolSearchViewModel.width), height: 10 + searchH + 8 + SymbolSearchRowsView.visibleHeight(of: viewModel.state) + 10)
    }

    override public func layout() {
        super.layout()
        let w = bounds.width
        let searchH = KeelMetrics.searchFieldSidebarHeight
        searchField.frame = CGRect(x: 0, y: 0, width: w, height: searchH)
        let listY: CGFloat = searchH + 8
        let listH = max(0, bounds.height - listY)
        scrollView.frame = CGRect(x: 0, y: listY, width: w, height: listH)

        let state = viewModel.state
        scrollView.fitDocument { _ in state.rows.isEmpty ? max(KeelMetrics.tableRowHeight, listH) : SymbolSearchRowsView.height(of: state) }
    }
}

@MainActor
final class SymbolSearchRowsView: KeelFlippedView, KeelThemeable {
    var state: SymbolSearchState = .hint("") {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onHoverSymbol: ((String) -> Void)?
    var onPickSymbol: ((String) -> Void)?

    private var trackingAreaRef: NSTrackingArea?

    /// The head "Suggested" above the rows.
    private static func top(of state: SymbolSearchState) -> CGFloat {
        if case .suggested = state { CGFloat(SymbolSearchViewModel.headHeight) } else { 0 }
    }

    static func height(of state: SymbolSearchState) -> CGFloat {
        top(of: state) + CGFloat(state.rows.count) * CGFloat(SymbolSearchViewModel.rowHeight)
    }

    /// Without rows there is one line of text.
    static func visibleHeight(of state: SymbolSearchState) -> CGFloat {
        let rows = min(SymbolSearchViewModel.visibleRows, state.rows.count)
        return rows == 0 ? 30 : top(of: state) + CGFloat(rows) * CGFloat(SymbolSearchViewModel.rowHeight)
    }

    func rowRect(_ index: Int) -> CGRect {
        let height = CGFloat(SymbolSearchViewModel.rowHeight)
        return CGRect(x: 0, y: Self.top(of: state) + CGFloat(index) * height, width: bounds.width, height: height)
    }

    private func row(at event: NSEvent) -> SymbolSearchRow? {
        let place = convert(event.locationInWindow, from: nil)
        return state.rows.indices.first { rowRect($0).contains(place) }.map { state.rows[$0] }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func accessibilityChildren() -> [Any]? {
        switch state {
        case .hint(let text), .searching(let text), .message(let text):
            return [KeelChoiceElement.text(text, rect: CGRect(x: 7, y: 4, width: max(0, bounds.width - 14), height: 20), in: self)]
        case .results(let rows), .suggested(_, let rows):
            let head: [Any] = if case .suggested(let title, _) = state {
                [KeelChoiceElement.text(title, rect: headRect, in: self)]
            } else {
                []
            }
            return head + rows.enumerated().map { index, row in
                KeelChoiceElement.make(
                    label: [row.symbol, row.name, row.trailingText].filter { !$0.isEmpty }.spokenList(),
                    help: row.tooltip,
                    role: .button,
                    rect: rowRect(index),
                    in: self,
                    isSelected: row.isHighlighted,
                    isEnabled: row.canAdd
                ) { [weak self] in self?.onPickSymbol?(row.symbol) }
            }
        }
    }

    private var headRect: CGRect { CGRect(x: 7, y: 3, width: max(0, bounds.width - 14), height: 15) }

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
        if let row = row(at: event), row.canAdd { onHoverSymbol?(row.symbol) }
    }

    override func mouseDown(with event: NSEvent) {
        if let row = row(at: event), row.canAdd { onPickSymbol?(row.symbol) }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 0 else { return }

        switch state {
        case .hint(let msg), .searching(let msg), .message(let msg):
            KeelTypography.drawSingleLine(
                msg,
                in: CGRect(x: 7, y: 4, width: max(0, w - 14), height: 20),
                font: KeelTypography.font(.callout, tabularDigits: false),
                color: theme.glassSecondaryInk,
                alignment: .left
            )

        case .results(let rows), .suggested(_, let rows):
            if case .suggested(let title, _) = state {
                KeelTypography.drawSingleLine(
                    title, in: headRect, font: KeelTypography.systemFont(ofSize: 11, weight: .semibold), color: theme.glassSecondaryInk, alignment: .left
                )
            }
            let rowH = CGFloat(SymbolSearchViewModel.rowHeight)
            for (idx, row) in rows.enumerated() {
                let rRect = rowRect(idx)
                let symFont = KeelTypography.systemFont(ofSize: 13, weight: row.canAdd ? .semibold : .medium)
                let nameFont = KeelTypography.font(.body, tabularDigits: false)
                let trailFont = KeelTypography.font(.callout, tabularDigits: false)

                let symColor: NSColor
                let secColor: NSColor
                if row.isHighlighted && row.canAdd {
                    KeelDrawing.fillRoundedRect(rRect, radius: 6, color: theme.tint)
                    symColor = theme.onTint
                    secColor = theme.onTint
                } else if !row.canAdd {
                    symColor = theme.glassSecondaryInk
                    secColor = theme.glassSecondaryInk
                } else {
                    symColor = theme.glassInk
                    secColor = theme.glassSecondaryInk
                }

                let trailW = ceil(KeelTypography.measureSingleLine(row.trailingText, font: trailFont).width) + 4
                let symW = max(54, ceil(KeelTypography.measureSingleLine(row.symbol, font: symFont).width) + 2)
                let symRect = CGRect(x: rRect.minX + 7, y: rRect.minY, width: symW, height: rowH)
                let trailRect = CGRect(x: rRect.maxX - 7 - trailW, y: rRect.minY, width: trailW, height: rowH)
                let nameRect = CGRect(
                    x: symRect.maxX + 8,
                    y: rRect.minY,
                    width: max(0, trailRect.minX - 8 - (symRect.maxX + 8)),
                    height: rowH
                )
                KeelTypography.drawSingleLine(row.symbol, in: symRect, font: symFont, color: symColor, alignment: .left)
                KeelTypography.drawSingleLine(row.name, in: nameRect, font: nameFont, color: secColor, alignment: .left)
                KeelTypography.drawSingleLine(row.trailingText, in: trailRect, font: trailFont, color: secColor, alignment: .right)
            }
        }
    }
}
