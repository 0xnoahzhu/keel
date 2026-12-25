import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The search of the toolbar while it is open (`⌘K`, a click on the field; `palette.html`, `palette.css`, A60).
///
/// There is one field and never two (the owner, 2026-12-23): the panel stands exactly on the field of the toolbar, its first line
/// is that field with the same height, icon, text and place, and the results hang under it, as wide as the field. It finds symbols
/// and companies only; Return or a click opens one on Trade.
@MainActor
public final class CommandPalettePopover: KeelFlippedView, KeelThemeable {
    /// The results need this much. A field that a narrow window has made smaller opens to the right, over the bell and the lock, so that
    /// its text stays where it is, and only as far to the left as the edge of the window asks for.
    static let narrowestWidth: CGFloat = 420
    static let maximumBodyHeight: CGFloat = 460

    public let store: KeelStore
    public private(set) var viewModel: CommandPaletteViewModel?

    public var theme: KeelTheme {
        didSet {
            panel.theme = theme
        }
    }

    let panel: SearchPanelView
    private var lastAnchor: CGRect?
    /// The text whose answer has not come yet.
    private var searchedText: String?
    private var storeObserverToken: UUID?
    private var wasOpen = false

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.panel = SearchPanelView(theme: theme)
        super.init(frame: .zero)
        addSubview(panel)
        takesKeyboard(first: { [weak self] in self?.panel.field })

        wireCallbacks()
        storeObserverToken = store.addObserver(isVisible: { [weak self] in
            guard let self else { return false }
            return self.isOpenInStore || self.wasOpen
        }) { [weak self] in
            self?.syncWithStore()
        }
        syncWithStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var isOpenInStore: Bool { !store.isLocked && store.overlays.popover?.id == "palette" }

    /// Unregisters the store observer prior to teardown.
    public func stop() {
        searchedText = nil
        if let token = storeObserverToken {
            store.removeObserver(token)
            storeObserverToken = nil
        }
    }

    // MARK: - Place

    /// Puts the panel on `anchor`, the search field of the toolbar.
    public func place(at anchor: CGRect, within windowBounds: CGRect) {
        lastAnchor = anchor
        frame = windowBounds
        if viewModel == nil { ensureViewModel() }
        refresh()
    }

    private func layoutPanel() {
        guard let anchor = lastAnchor, bounds.width > 0 else { return }
        let width = min(max(anchor.width, Self.narrowestWidth), bounds.width - 16)
        let height = min(Self.maximumBodyHeight, panel.preferredHeight(forWidth: width), max(anchor.height, bounds.height - anchor.minY - 16))
        panel.frame = CGRect(x: max(8, min(anchor.minX, bounds.width - 8 - width)), y: anchor.minY, width: width, height: height)
    }

    // MARK: - Text and Keys

    public var queryText: String {
        get { viewModel?.query ?? "" }
        set { setQuery(newValue) }
    }

    /// Takes the text of the field and asks IB for it.
    public func setQuery(_ text: String) {
        ensureViewModel()
        store.heldReturn.end()
        viewModel?.type(text)
        searchSymbols()
        refresh()
    }

    /// `↑`, `↓`, `Return` and `Esc`.
    @discardableResult
    public func handlePaletteKey(_ event: KeyInputEvent) async -> CommandPaletteViewModel.KeyOutcome {
        ensureViewModel()
        guard let outcome = viewModel?.handleKey(event) else { return .ignored }
        switch outcome {
        case .ignored: break
        case .handled: refresh()
        case .wait: holdReturn()
        case .close: close()
        case .open(let contract): await store.openFromSearch(contract)
        }
        return outcome
    }

    /// Return: what the arrow keys or the pointer have chosen, or else what stands in the field (`ReturnInField`). It is decided
    /// now: an answer or a refusal that comes a moment later changes nothing.
    private func pressReturn(isAnswered: Bool = false) -> Contract? {
        ensureViewModel()
        // Typed during an outage that is over.
        if !isAnswered, viewModel?.wasNotAsked == true { searchSymbols() }
        if isAnswered { viewModel?.forgetPointedRow() }
        let outcome = viewModel?.takeReturn()
        refresh()
        if outcome == .wait { holdReturn() }
        guard case .open(let contract) = outcome else { return nil }
        return contract
    }

    private func holdReturn() {
        let typed = queryText
        store.holdReturn(
            in: .palette,
            stands: { [weak self] in self?.store.overlays.popover?.id == "palette" && self?.queryText == typed },
            answer: { [weak self] in
                guard let self else { return .refused }
                self.takeAnswer()
                return self.viewModel?.returnAnswer ?? .refused
            },
            take: { [weak self] in
                if let self, let contract = self.pressReturn(isAnswered: true) { await self.store.openFromSearch(contract) }
            }
        )
    }

    // MARK: - Store Synchronization

    private func ensureViewModel() {
        if viewModel == nil {
            viewModel = store.commandPalette()
        } else if let environment = store.paletteEnvironment() {
            viewModel?.receive(environment)
        }
    }

    private func syncWithStore() {
        let isOpen = isOpenInStore
        if isOpen, !wasOpen {
            viewModel = store.commandPalette()
            if let argument = store.overlays.popover?.argument, !argument.isEmpty { viewModel?.type(argument) }
            searchSymbols()
        } else if isOpen {
            takeAnswer()
            ensureViewModel()
        } else if wasOpen {
            store.askForPricesInSearch(of: [])
        }
        wasOpen = isOpen
        if isOpen { refresh() }
    }

    private func refresh() {
        viewModel?.isReturnHeld = store.heldReturn.isHeld(in: .palette)
        guard let viewModel else { return }
        panel.show(viewModel)
        layoutPanel()
        // While IB is still asked the rows are not the last ones.
        if wasOpen, searchedText == nil { store.askForPricesInSearch(of: viewModel.rows.map(\.contract)) }
    }

    /// Asks IB for what is typed. An answer from before is there at once.
    private func searchSymbols() {
        searchedText = store.isStarted ? viewModel?.searchText : nil
        let reading = store.searchSymbolsForPalette(searchedText ?? "")
        guard let searchedText else { return }
        viewModel?.receive(reading, for: searchedText)
        if case .waiting = reading { return }
        self.searchedText = nil
    }

    /// Takes what IB has answered meanwhile for the text in the field.
    private func takeAnswer() {
        guard let text = searchedText else { return }
        let reading = store.symbolSearchReading(text)
        if case .waiting = reading { return }
        searchedText = nil
        ensureViewModel()
        viewModel?.receive(reading, for: text)
    }

    private func wireCallbacks() {
        panel.field.cancelsAtOnce = true
        panel.field.onTextChanged = { [weak self] in self?.setQuery($0) }
        panel.field.onCancel = { [weak self] in
            guard let self else { return }
            self.store.keyAnswers.answer { self.close() }
        }
        panel.field.onSubmit = { [weak self] _ in
            guard let self, let contract = self.pressReturn() else { return }
            self.store.keyAnswers.answer { await self.store.openFromSearch(contract) }
        }
        panel.field.onMoveInResults = { [weak self] step in
            guard let self else { return false }
            self.ensureViewModel()
            self.viewModel?.moveHighlight(by: step)
            self.refresh()
            return true
        }
        panel.onHoverRow = { [weak self] id in
            guard let self, self.viewModel?.highlightedRow?.id != id else { return }
            self.viewModel?.highlight(id)
            self.refresh()
        }
        panel.onSelectRow = { [weak self] row in
            guard let self else { return }
            self.store.keyAnswers.answer { await self.store.openFromSearch(row.contract) }
        }
    }

    override public func mouseDown(with event: NSEvent) {
        if !panel.frame.contains(convert(event.locationInWindow, from: nil)) { close() }
    }

    /// Closes the search and nothing that lies under it, also when somebody has closed it already.
    private func close() {
        if store.overlays.popover?.id == "palette" { store.closePopover() }
    }
}

// MARK: - The Panel: the Field, and Under It the Results

@MainActor
final class SearchPanelView: KeelFlippedView, KeelThemeable {
    private static let fieldHeight = KeelMetrics.toolbarGroupHeight
    private static let radius = KeelMetrics.toolbarGroupHeight * 0.5

    var theme: KeelTheme {
        didSet {
            let active = activeTheme
            glassBody.theme = active
            glassBody.tint = KeelLayerSurfaceView.popoverGlassTint(for: active)
            glassBody.plainFill = active.searchPanelFill
            field.theme = active.onGlass
            results.applyKeelTheme(active.onGlass)
            updateShadow()
            glassBody.needsDisplay = true
        }
    }

    let glassBody: KeelGlassBody
    let field: KeelSearchField
    var onHoverRow: ((String) -> Void)?
    var onSelectRow: ((PaletteRow) -> Void)?

    private let scroll = KeelScrollView()
    private let results = KeelFlippedView()
    private lazy var kept = KeptViews(in: results)
    private var shown: CommandPaletteViewModel?

    init(theme: KeelTheme) {
        self.theme = theme
        var active = theme
        active.isWindowInactive = false
        glassBody = KeelGlassBody(
            cornerRadius: Self.radius,
            tint: KeelLayerSurfaceView.popoverGlassTint(for: active),
            isInteractive: false,
            theme: active
        )
        glassBody.plainFill = active.searchPanelFill
        field = KeelSearchField(shortcutHint: "esc", surfaceStyle: .panel, theme: active.onGlass)
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        glassBody.onDraw = { [weak self] rect in self?.drawGlassChrome(in: rect) }
        addSubview(glassBody)
        addSubview(field)
        scroll.wantsLayer = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = results
        addSubview(scroll)
        updateShadow()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var activeTheme: KeelTheme {
        var active = theme
        active.isWindowInactive = false
        return active
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateShadow()
    }

    private func updateShadow() {
        guard glassBody.isPlain else {
            self.shadow = nil
            return
        }
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.2)
        shadow.shadowBlurRadius = 40
        shadow.shadowOffset = NSSize(width: 0, height: -16)
        self.shadow = shadow
    }

    func show(_ viewModel: CommandPaletteViewModel) {
        shown = viewModel
        field.placeholder = viewModel.placeholder
        setAccessibilityLabel(viewModel.placeholder)
        if field.text != viewModel.query { field.text = viewModel.query }
        fill(width: bounds.width)
        needsLayout = true
        needsDisplay = true
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let height = fill(width: width)
        return Self.fieldHeight + (height > 0 ? height : 0)
    }

    /// The search comes here at every price too: a row stays where it is and only changes its text, so that no click is lost.
    @discardableResult
    private func fill(width: CGFloat) -> CGFloat {
        guard let shown, width > 0 else { return 0 }
        let rowX: CGFloat = 5, rowWidth = width - 2 * rowX
        let rowTheme = activeTheme.onGlass
        let height: CGFloat = kept.refill {
            var y: CGFloat = 4
            @MainActor func line(_ name: String, _ text: String, isCaption: Bool) {
                let view = kept.view(name) { SearchLineView(theme: rowTheme) }
                view.show(text, isCaption: isCaption)
                let height = view.height(forWidth: rowWidth)
                view.frame = CGRect(x: rowX, y: y, width: rowWidth, height: height)
                y += height
            }
            if let empty = shown.emptyText { line("empty", empty, isCaption: false) }
            if let caption = shown.caption { line("caption", caption, isCaption: true) }
            for row in shown.rows {
                let view = kept.view(row.id) { SearchRowView(theme: rowTheme) }
                view.onHover = { [weak self] in self?.onHoverRow?($0) }
                view.onSelect = { [weak self] in self?.onSelectRow?($0) }
                view.show(row, isHighlighted: row.id == shown.highlightedRow?.id)
                view.frame = CGRect(x: rowX, y: y, width: rowWidth, height: SearchRowView.height)
                y += SearchRowView.height
            }
            if let searching = shown.searchingText { line("searching", searching, isCaption: false) }
            return y == 4 ? 0 : y + 7
        }
        results.frame = CGRect(x: 0, y: 0, width: width, height: height)
        return height
    }

    override func layout() {
        super.layout()
        glassBody.frame = bounds
        updateShadow()
        field.frame = CGRect(x: 0, y: 0, width: bounds.width, height: Self.fieldHeight)
        scroll.frame = CGRect(x: 0, y: Self.fieldHeight, width: bounds.width, height: max(0, bounds.height - Self.fieldHeight))
        if let scrollLayer = scroll.layer {
            scrollLayer.cornerRadius = Self.radius
            scrollLayer.maskedCorners = scrollLayer.isGeometryFlipped
                ? [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            scrollLayer.masksToBounds = true
        }
        fill(width: scroll.contentSize.width)
        // A bar that is always there took its room only now.
        if results.frame.width != scroll.contentSize.width { fill(width: scroll.contentSize.width) }
        // The arrow keys walk past the edge.
        if let row = shown?.highlightedRow, let view = results.subviews.first(where: { ($0 as? SearchRowView)?.row?.id == row.id }) {
            results.scrollToVisible(view.frame)
        }
    }

    override func mouseDown(with event: NSEvent) {
        // The ground between the rows is no way out.
    }

    private func drawGlassChrome(in rect: CGRect) {
        let theme = activeTheme
        if glassBody.isPlain {
            KeelDrawing.strokeRoundedRect(rect, radius: Self.radius, lineWidth: theme.increaseContrast ? 1.0 : 0.5, color: theme.searchPanelEdge)
        }
        guard rect.height > Self.fieldHeight + 1 else { return }
        (glassBody.isPlain ? theme.line : theme.glassDivider).setFill()
        CGRect(x: 0, y: Self.fieldHeight, width: rect.width, height: 0.5).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        // Background, hairline, and separator live on `glassBody`.
    }
}

/// The caption `Recent`, or a sentence in place of rows.
@MainActor
private final class SearchLineView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme { didSet { needsDisplay = true } }
    private var text = ""
    private var isCaption = false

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

    func show(_ text: String, isCaption: Bool) {
        self.text = text
        self.isCaption = isCaption
        setAccessibilityValue(text)
        needsDisplay = true
    }

    private var style: KeelTextStyle { isCaption ? .subheadline : .body }
    /// `.pal-cap` and `.pal-none`
    private var insets: (top: CGFloat, bottom: CGFloat) { isCaption ? (8, 4) : (14, 14) }

    func height(forWidth width: CGFloat) -> CGFloat {
        let attributes = KeelTypography.attributes(style: style, color: theme.muted, lineBreakMode: .byWordWrapping)
        let room = CGSize(width: max(40, width - SearchRowView.textStart - 9), height: .greatestFiniteMagnitude)
        return ceil((text as NSString).boundingRect(with: room, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes).height) + insets.top + insets.bottom
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = CGRect(
            x: SearchRowView.textStart, y: insets.top, width: max(0, bounds.width - SearchRowView.textStart - 9),
            height: max(0, bounds.height - insets.top - insets.bottom)
        )
        if isCaption {
            KeelTypography.drawSingleLine(
                text, in: rect, font: KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false), color: theme.muted, alignment: .left
            )
        } else {
            KeelTypography.drawWrapped(text, in: rect, style: .body, color: theme.muted, alignment: .left)
        }
    }
}

/// `NVDA  NVIDIA Corp  Held        184.35  +3.34%`
@MainActor
final class SearchRowView: KeelFlippedView, KeelThemeable {
    /// The symbols stand under the text of the field.
    static let textStart: CGFloat = 26.5
    static var height: CGFloat { max(32, ceil(KeelTypography.font(.body).boundingRectForFont.height) + 10) }

    var theme: KeelTheme { didSet { needsDisplay = true } }
    private(set) var row: PaletteRow?
    var onHover: ((String) -> Void)?
    var onSelect: ((PaletteRow) -> Void)?
    private var isHighlighted = false
    private var area: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ row: PaletteRow, isHighlighted: Bool) {
        guard self.row != row || self.isHighlighted != isHighlighted else { return }
        self.row = row
        self.isHighlighted = isHighlighted
        toolTip = row.name
        setAccessibilityLabel(row.spokenText)
        setAccessibilitySelected(isHighlighted)
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        self.area = area
    }

    // A panel that opens under a pointer that rests chooses nothing: only a pointer that moves does.
    override func mouseMoved(with event: NSEvent) {
        if let row { onHover?(row.id) }
    }

    override func mouseDown(with event: NSEvent) {
        if let row { onSelect?(row) }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let row else { return false }
        onSelect?(row)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row else { return }
        if isHighlighted { KeelDrawing.fillRoundedRect(bounds, radius: 8, color: theme.tint) }
        let ink = isHighlighted ? theme.onTint : theme.glassInk
        let quiet = isHighlighted ? theme.onTint : theme.glassSecondaryInk
        let words = KeelTypography.font(.body, tabularDigits: false)
        let figures = KeelTypography.figures(.body)
        let strong = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: false)
        func width(_ text: String, _ font: NSFont) -> CGFloat { ceil(KeelTypography.measureSingleLine(text, font: font).width) + 1 }
        func write(_ text: String, x: CGFloat, width: CGFloat, font: NSFont, color: NSColor, alignment: NSTextAlignment = .left) {
            KeelTypography.drawSingleLine(
                text, in: CGRect(x: x, y: 0, width: max(0, width), height: bounds.height), font: font, color: color, alignment: alignment
            )
        }

        // From the right: the change and the price are always whole, in Menlo figures.
        let changeWidth = max(68, width(row.changeText, figures))
        var end = bounds.width - 9 - changeWidth
        let tone: NSColor = isHighlighted ? theme.onTint : row.changeTone == .up ? theme.rise : row.changeTone == .down ? theme.fall : theme.muted
        write(row.changeText, x: end, width: changeWidth, font: figures, color: tone, alignment: .right)
        let lastWidth = width(row.lastText, figures)
        end -= 8 + lastWidth
        write(row.lastText, x: end, width: lastWidth, font: figures, color: ink, alignment: .right)
        end -= 8

        // From the left: the symbol, the name, and whole after it what the symbol is and whether it is held. A long name is cut.
        let symbolWidth = max(54, width(row.symbol, strong))
        write(row.symbol, x: Self.textStart, width: symbolWidth, font: strong, color: ink)
        let start = Self.textStart + symbolWidth + 8
        let tags = [row.kindText, row.heldText].compactMap(\.self).map { KeelTagModel(text: $0) }
        let tagsWidth = tags.map { KeelTagView.measuredSize(for: $0).width + 8 }.reduce(0, +)
        let nameWidth = min(width(row.name, words), max(0, end - 8 - start - tagsWidth))
        write(row.name, x: start, width: nameWidth, font: words, color: quiet)
        var x = start + nameWidth + 8
        for tag in tags {
            let size = KeelTagView.measuredSize(for: tag)
            let box = CGRect(x: x, y: (bounds.height - size.height) * 0.5, width: size.width, height: size.height)
            KeelTagView.draw(model: tag, in: box, theme: theme, isOnFocusedSelectedRow: isHighlighted)
            x += size.width + 8
        }
    }
}
