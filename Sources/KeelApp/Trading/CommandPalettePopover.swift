import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `⌘K` Command Palette Liquid Glass popover (`640 × up to 460 pt`; `FEATURE-SPEC.md` §1, `palette.html`, `palette.css`,
/// `palette-typed-order-dark.png`, `PLAN.md` A06).
///
/// Supports:
/// - Symbol search (local universe + `store.searchSymbolsForPalette(_:)`), with inline `[Chart] [Options] [Buy] [Sell]` mini actions.
/// - Typed natural-language order parsing (`buy 100 nvda at 184 stop 180`, `sell aapl 50 stp 220`, `close nvda`), rendering
///   `PaletteOrderCard` with `[Open Ticket]`, `[Review…]`, and `"Nothing is sent from here."` (never 1-step execution).
/// - Replay date/time jumps (`replay 10:15`, `yesterday`, `today`), menu commands with shortcut keycaps, pages, lists, recents, and examples.
@MainActor
public final class CommandPalettePopover: KeelFlippedView, KeelThemeable {
    public static let preferredBodySize = CGSize(width: 640, height: 360)
    public static let maximumBodyHeight: CGFloat = 460

    public let store: KeelStore
    public let popoverView: KeelPopoverView

    public private(set) var viewModel: CommandPaletteViewModel?

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            popoverView.theme = theme
            bodyView.theme = theme
            needsDisplay = true
        }
    }

    private let bodyView: CommandPaletteContentBodyView
    private var lastAnchor: CGRect?
    private var lastWindowBounds: CGRect?
    /// The text whose answer has not come yet.
    private var searchedText: String?
    private var storeObserverToken: UUID?
    private var wasPopoverOpen: Bool = false

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let body = CommandPaletteContentBodyView(localizer: store.localizer, theme: theme)
        self.bodyView = body
        self.popoverView = KeelPopoverView(
            contentView: body,
            contentInsets: NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0),
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(popoverView)

        wireCallbacks()
        storeObserverToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store else { return false }
            let open = !store.isLocked && store.overlays.popover?.id == "palette"
            return open || (self?.wasPopoverOpen == true)
        }) { [weak self] in
            self?.syncWithStore()
        }
        syncWithStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    /// Unregisters the store observer prior to teardown.
    public func stop() {
        searchedText = nil
        if let token = storeObserverToken {
            store.removeObserver(token)
            storeObserverToken = nil
        }
    }

    // MARK: - Public Placement & Programmatic Test Entry Points

    public var queryText: String {
        get { viewModel?.query ?? "" }
        set { setQuery(newValue) }
    }

    /// Sets the palette search/order query synchronously and triggers async IB symbol search when applicable.
    public func setQuery(_ text: String) {
        ensureViewModel()
        store.heldReturn.end()
        viewModel?.type(text)
        searchSymbols()
        refreshBodyAndPlacement()
        askForMissingPrice()
    }

    /// A typed order that waits for a price asks for it; the line is read again when it comes.
    private func askForMissingPrice() {
        guard store.isStarted, let contract = viewModel?.contractWithoutPrice else { return }
        let store = self.store
        // A contract that a search has named brings its price only when the store knows it.
        store.rememberContract(contract)
        Task { @MainActor in await store.askForPrice(ofTyped: contract) }
    }

    /// Places the `640 pt` Command Palette Liquid Glass popover relative to `anchor` within `windowBounds`.
    public func place(at anchor: CGRect, within windowBounds: CGRect) {
        if viewModel == nil || !bodyView.hasConfiguredContent {
            ensureViewModel()
            if let vm = viewModel {
                bodyView.configure(viewModel: vm, localizer: store.localizer)
            }
        }
        applyPopoverPlacement(at: anchor, within: windowBounds)
    }

    private func applyPopoverPlacement(at anchor: CGRect, within windowBounds: CGRect) {
        lastAnchor = anchor
        lastWindowBounds = windowBounds
        frame = windowBounds

        let desiredH = min(Self.maximumBodyHeight, max(220, bodyView.preferredBodyHeight))
        let bodySize = CGSize(width: Self.preferredBodySize.width, height: desiredH)
        let placementBounds = CGRect(
            x: 8,
            y: 8,
            width: max(320, windowBounds.width - 16),
            height: max(240, windowBounds.height - 16)
        )
        _ = popoverView.place(
            at: anchor,
            bodySize: bodySize,
            preferredSide: .bottom,
            alignment: .end,
            bounds: placementBounds
        )
    }

    /// Handles a `KeyInputEvent` (`↑`, `↓`, `Return`, `Esc`), executing the chosen `PaletteAction` through `KeelStore`.
    @discardableResult
    public func handlePaletteKey(_ event: KeyInputEvent) async -> CommandPaletteViewModel.KeyOutcome {
        ensureViewModel()
        guard var vm = viewModel else { return .ignored }
        let outcome = vm.handleKey(event)
        viewModel = vm
        switch outcome {
        case .ignored:
            return .ignored
        case .handled:
            refreshBodyAndPlacement()
            return .handled
        case .wait:
            holdReturn()
            return .wait
        case .close:
            close()
            return .close
        case .perform(let action):
            await executePaletteAction(action)
            return .perform(action)
        }
    }

    /// Return: what the arrow keys or the pointer have chosen, or else what stands in the field (`ReturnInField`). It is decided
    /// now: an answer or a refusal that comes a moment later changes nothing.
    private func pressReturn(isAnswered: Bool = false) -> PaletteAction? {
        ensureViewModel()
        // Typed during an outage that is over.
        if !isAnswered, viewModel?.wasNotAsked == true { searchSymbols() }
        guard var vm = viewModel else { return nil }
        if isAnswered { vm.forgetPointedRow() }
        let outcome = vm.takeReturn()
        viewModel = vm
        refreshBodyAndPlacement()
        if outcome == .wait { holdReturn() }
        guard case .perform(let action) = outcome else { return nil }
        return action
    }

    private func holdReturn() {
        let typed = queryText
        store.holdReturn(
            in: .palette,
            stands: { [weak self] in self?.store.overlays.popover?.id == "palette" && self?.queryText == typed },
            answer: { [weak self] in
                guard let self else { return .refused }
                self.takeAnswer()
                // A typed order can wait for a price too.
                if self.searchedText == nil { self.ensureViewModel() }
                return self.viewModel?.returnAnswer ?? .refused
            },
            take: { [weak self] in
                if let self, let action = self.pressReturn(isAnswered: true) { await self.executePaletteAction(action) }
            }
        )
    }

    /// Triggers `[Open Ticket]` on the active `PaletteOrderCard` if valid.
    @discardableResult
    public func triggerOrderOpenTicket() async -> Bool {
        await triggerOrderButton(id: "ticket")
    }

    /// Triggers `[Review…]` on the active `PaletteOrderCard` if valid (opens Order Window + In-Window Review, never sends).
    @discardableResult
    public func triggerOrderReview() async -> Bool {
        await triggerOrderButton(id: "review")
    }

    private func triggerOrderButton(id: String) async -> Bool {
        ensureViewModel()
        guard var vm = viewModel,
              let card = vm.rows.compactMap(\.order).first,
              let button = card.buttons.first(where: { $0.id == id }),
              let action = vm.choose(button) else {
            return false
        }
        viewModel = vm
        await executePaletteAction(action)
        return true
    }

    // MARK: - Store Synchronization & Actions

    private func ensureViewModel() {
        if var existing = viewModel {
            if let env = store.paletteEnvironment() {
                existing.receive(env)
                viewModel = existing
            }
        } else {
            viewModel = store.commandPalette()
        }
    }

    private func syncWithStore() {
        let isOpenNow = !store.isLocked && (store.overlays.popover?.id == "palette")
        if isOpenNow && !wasPopoverOpen {
            var fresh = store.commandPalette()
            if let initialArg = store.overlays.popover?.argument, !initialArg.isEmpty {
                fresh?.type(initialArg)
            }
            viewModel = fresh
            searchSymbols()
        } else if isOpenNow {
            takeAnswer()
            if var existing = viewModel, let env = store.paletteEnvironment() {
                existing.receive(env)
                viewModel = existing
            } else {
                viewModel = store.commandPalette()
            }
        }
        wasPopoverOpen = isOpenNow

        if isOpenNow {
            refreshBodyAndPlacement()
        }
    }

    private func refreshBodyAndPlacement() {
        viewModel?.isReturnHeld = store.heldReturn.isHeld(in: .palette)
        guard let vm = viewModel else { return }
        bodyView.configure(viewModel: vm, localizer: store.localizer)
        if let anchor = lastAnchor, let winBounds = lastWindowBounds, bounds.width > 0 {
            applyPopoverPlacement(at: anchor, within: winBounds)
        }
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
        askForMissingPrice()
    }

    private func executePaletteAction(_ action: PaletteAction) async {
        let recents = viewModel?.recents ?? []
        _ = await store.perform(action, recents: recents)
    }

    private func wireCallbacks() {
        popoverView.onCancel = { [weak self] in
            guard let self else { return }
            self.store.keyAnswers.answer { self.close() }
        }

        bodyView.onQueryChanged = { [weak self] text in
            self?.setQuery(text)
        }
        bodyView.onMoveHighlight = { [weak self] step in
            guard let self else { return }
            self.ensureViewModel()
            self.viewModel?.moveHighlight(by: step)
            self.refreshBodyAndPlacement()
        }
        bodyView.onHoverRow = { [weak self] rowId in
            guard let self else { return }
            guard self.viewModel?.highlightedRow?.id != rowId else { return }
            self.viewModel?.highlight(rowId)
            if let vm = self.viewModel {
                self.bodyView.configure(viewModel: vm, localizer: self.store.localizer)
            }
        }
        bodyView.onSubmitHighlighted = { [weak self] in
            guard let self, let action = self.pressReturn() else { return }
            self.store.keyAnswers.answer { await self.executePaletteAction(action) }
        }
        bodyView.onSelectRow = { [weak self] row in
            guard let self else { return }
            self.ensureViewModel()
            guard var vm = self.viewModel else { return }
            let action = vm.choose(row)
            self.viewModel = vm
            self.refreshBodyAndPlacement()
            if let action {
                Task { @MainActor in
                    await self.executePaletteAction(action)
                }
            }
        }
        bodyView.onSelectButton = { [weak self] button in
            guard let self else { return }
            self.ensureViewModel()
            guard var vm = self.viewModel, let action = vm.choose(button) else { return }
            self.viewModel = vm
            Task { @MainActor in
                await self.executePaletteAction(action)
            }
        }
        bodyView.onEscape = { [weak self] in
            guard let self else { return }
            self.store.keyAnswers.answer { self.close() }
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !popoverView.frame.contains(pt) { close() }
    }

    /// Closes the palette and nothing that lies under it, also when somebody has closed it already.
    private func close() {
        if store.overlays.popover?.id == "palette" { store.closePopover() }
    }
}

// MARK: - Command Palette Body View (`44 pt` Search Input + Scrollable Groups + `30 pt` Footer)

@MainActor
private final class CommandPaletteContentBodyView: KeelFlippedView, NSTextFieldDelegate, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            updateInputFieldStyling()
            resultsDocumentView.applyKeelTheme(theme)
            needsDisplay = true
        }
    }

    var onQueryChanged: ((String) -> Void)?
    var onMoveHighlight: ((Int) -> Void)?
    var onHoverRow: ((String) -> Void)?
    var onSubmitHighlighted: (() -> Void)?
    var onSelectRow: ((PaletteRow) -> Void)?
    var onSelectButton: ((PaletteButton) -> Void)?
    var onEscape: (() -> Void)?

    private var localizer: Localizer
    private var placeholderText: String = ""
    private(set) var preferredBodyHeight: CGFloat = 320
    private(set) var hasConfiguredContent: Bool = false

    private let inputField = NSTextField()
    private let resultsScrollView = NSScrollView()
    private let resultsDocumentView = KeelFlippedView()
    private var shown: (viewModel: CommandPaletteViewModel, localizer: Localizer)?
    private var filledWidth: CGFloat = 0
    private lazy var resultRows = KeptViews(in: resultsDocumentView)

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        inputField.isBordered = false
        inputField.drawsBackground = false
        inputField.focusRingType = .none
        inputField.usesSingleLineMode = true
        inputField.lineBreakMode = .byTruncatingTail
        inputField.delegate = self
        addSubview(inputField)

        resultsScrollView.drawsBackground = false
        resultsScrollView.borderType = .noBorder
        resultsScrollView.hasVerticalScroller = true
        resultsScrollView.hasHorizontalScroller = false
        resultsScrollView.autohidesScrollers = true
        resultsScrollView.scrollerStyle = .overlay
        resultsScrollView.documentView = resultsDocumentView
        addSubview(resultsScrollView)

        updateInputFieldStyling()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func updateInputFieldStyling() {
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        let font = KeelTypography.systemFont(ofSize: 17, weight: .regular, tabularDigits: true)
        inputField.applyLook(
            font: font,
            color: activeTheme.glassInk,
            alignment: (activeTheme.layoutDirection == .rightToLeft) ? .right : .left,
            placeholder: placeholderText,
            placeholderColor: activeTheme.glassSecondaryInk
        )
    }

    func configure(viewModel: CommandPaletteViewModel, localizer: Localizer) {
        self.localizer = localizer
        self.placeholderText = viewModel.placeholder
        inputField.setSpokenName(viewModel.placeholder)
        setAccessibilityLabel(viewModel.placeholder)
        if inputField.stringValue != viewModel.query {
            inputField.stringValue = viewModel.query
        }
        updateInputFieldStyling()

        shown = (viewModel, localizer)
        filledWidth = resultsScrollView.contentSize.width
        let totalW: CGFloat = filledWidth > 40 ? filledWidth : CommandPalettePopover.preferredBodySize.width
        let rowX: CGFloat = 6
        let rowW = max(240, totalW - 12)
        let highlightedId = viewModel.highlightedRow?.id

        // The palette comes here at every quote too. A row stays as long as it shows the same, so that no click is lost.
        let y = resultRows.refill {
            var y: CGFloat = 4
            if let emptyText = viewModel.emptyText, !emptyText.isEmpty {
                let emptyView = resultRows.view("empty \(emptyText)") { PaletteEmptyResultView(text: emptyText, theme: theme) }
                let emptyH = emptyView.measuredHeight(forWidth: rowW)
                emptyView.frame = CGRect(x: rowX, y: y, width: rowW, height: emptyH)
                y += emptyH + 4
            } else {
                for group in viewModel.groups {
                    let capView = resultRows.view("caption \(group.title)") { PaletteGroupCaptionView(title: group.title, theme: theme) }
                    capView.frame = CGRect(x: rowX, y: y, width: rowW, height: 24)
                    y += 24

                    for row in group.rows {
                        let isHighlighted = (row.id == highlightedId)
                        if let orderCard = row.order {
                            let cardView = resultRows.view("order \(isHighlighted) \(orderCard.summary) \(orderCard.facts) \(orderCard.lines) \(orderCard.buttons.map(\.disabledReason))") {
                                PaletteOrderCardRowView(
                                    row: row,
                                    card: orderCard,
                                    isHighlighted: isHighlighted,
                                    theme: theme,
                                    onHover: { [weak self] id in self?.onHoverRow?(id) },
                                    onSelectCard: { [weak self] chosen in self?.onSelectRow?(chosen) },
                                    onSelectButton: { [weak self] btn in self?.onSelectButton?(btn) }
                                )
                            }
                            let cardH = cardView.measuredHeight(forWidth: rowW)
                            cardView.frame = CGRect(x: rowX, y: y, width: rowW, height: cardH)
                            y += cardH + 2
                        } else {
                            let itemView = resultRows.view("row \(isHighlighted) \(row.hashValue)") {
                                PaletteStandardRowView(
                                    row: row,
                                    isHighlighted: isHighlighted,
                                    theme: theme,
                                    onHover: { [weak self] id in self?.onHoverRow?(id) },
                                    onSelectRow: { [weak self] chosen in self?.onSelectRow?(chosen) },
                                    onSelectButton: { [weak self] btn in self?.onSelectButton?(btn) }
                                )
                            }
                            itemView.frame = CGRect(x: rowX, y: y, width: rowW, height: 28)
                            y += 29
                        }
                    }
                }
                if let searchingText = viewModel.searchingText {
                    let lineView = resultRows.view("searching") { PaletteEmptyResultView(text: searchingText, theme: theme) }
                    let lineH = lineView.measuredHeight(forWidth: rowW)
                    lineView.frame = CGRect(x: rowX, y: y, width: rowW, height: lineH)
                    y += lineH
                }
            }
            return y
        }

        let contentH = y + 6
        resultsDocumentView.frame = CGRect(x: 0, y: 0, width: totalW, height: contentH)
        preferredBodyHeight = 44 + contentH + 30
        hasConfiguredContent = true
        needsLayout = true
        needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) {
        onQueryChanged?(inputField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSubmitHighlighted?()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            onEscape?()
            return true
        }
        if commandSelector == #selector(NSResponder.moveDown(_:)) {
            onMoveHighlight?(1)
            return true
        }
        if commandSelector == #selector(NSResponder.moveUp(_:)) {
            onMoveHighlight?(-1)
            return true
        }
        return false
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        let isRTL = (theme.layoutDirection == .rightToLeft)

        if isRTL {
            inputField.frame = CGRect(x: 48, y: 10, width: max(0, w - 88), height: 24)
        } else {
            inputField.frame = CGRect(x: 38, y: 10, width: max(0, w - 86), height: 24)
        }
        resultsScrollView.frame = CGRect(x: 0, y: 44, width: w, height: max(0, h - 44 - 30))
        // The scroll bar takes a part of the width where macOS always shows it.
        resultsScrollView.tile()
        if let shown, resultsScrollView.contentSize.width != filledWidth {
            configure(viewModel: shown.viewModel, localizer: shown.localizer)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let escRect = escKeycapRect
        if escRect.insetBy(dx: -4, dy: -4).contains(pt) {
            onEscape?()
        }
    }

    private var escKeycapRect: CGRect {
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let x: CGFloat = isRTL ? 12 : (bounds.width - 12 - 28)
        return CGRect(x: x, y: 13, width: 28, height: 18)
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        var activeTheme = theme
        activeTheme.isWindowInactive = false
        let isRTL = (activeTheme.layoutDirection == .rightToLeft)

        // 1. Top `44 pt` search bar icon, `esc` keycap, and bottom hairline
        let iconX: CGFloat = isRTL ? (w - 14 - 16) : 14
        KeelDrawing.drawSymbol(
            named: "magnifyingglass",
            in: CGRect(x: iconX, y: 14, width: 16, height: 16),
            pointSize: 14.5,
            color: activeTheme.glassSecondaryInk
        )

        PaletteKeycapRenderer.drawKeycap("esc", in: escKeycapRect, isOnTint: false, theme: activeTheme)

        let topLine = NSBezierPath()
        topLine.lineWidth = 1.0
        topLine.move(to: CGPoint(x: 0, y: 44))
        topLine.line(to: CGPoint(x: w, y: 44))
        activeTheme.line.setStroke()
        topLine.stroke()

        // 2. Bottom `30 pt` keyboard legend footer (`↑ ↓ to move  ↩ to open ... Esc to close`)
        let footY = h - 30
        let botLine = NSBezierPath()
        botLine.lineWidth = 1.0
        botLine.move(to: CGPoint(x: 0, y: footY))
        botLine.line(to: CGPoint(x: w, y: footY))
        activeTheme.line.setStroke()
        botLine.stroke()

        let footFont = KeelTypography.font(.subheadline)
        let fg = activeTheme.glassSecondaryInk
        var cursorX: CGFloat = 12
        let capY = footY + 7

        PaletteKeycapRenderer.drawKeycap("\u{2191}", in: CGRect(x: cursorX, y: capY, width: 18, height: 16), isOnTint: false, theme: activeTheme)
        cursorX += 21
        PaletteKeycapRenderer.drawKeycap("\u{2193}", in: CGRect(x: cursorX, y: capY, width: 18, height: 16), isOnTint: false, theme: activeTheme)
        cursorX += 23

        let moveText = localizer.string("ticket.ui.paletteToMove")
        let moveW = KeelTypography.measureSingleLine(moveText, font: footFont).width
        KeelTypography.drawSingleLine(moveText, in: CGRect(x: cursorX, y: footY, width: moveW + 2, height: 30), font: footFont, color: fg, alignment: .left)
        cursorX += moveW + 12

        PaletteKeycapRenderer.drawKeycap("\u{21A9}", in: CGRect(x: cursorX, y: capY, width: 20, height: 16), isOnTint: false, theme: activeTheme)
        cursorX += 25

        let openText = localizer.string("ticket.ui.paletteToOpen")
        let openW = KeelTypography.measureSingleLine(openText, font: footFont).width
        KeelTypography.drawSingleLine(openText, in: CGRect(x: cursorX, y: footY, width: openW + 2, height: 30), font: footFont, color: fg, alignment: .left)

        let escCloseText = localizer.string("ticket.ui.paletteEscToClose")
        KeelTypography.drawSingleLine(
            escCloseText,
            in: CGRect(x: w - 12 - 140, y: footY, width: 140, height: 30),
            font: footFont,
            color: fg,
            alignment: .right
        )
    }
}

// MARK: - Palette Keycap, Group Caption, Order Card, & Row Subviews

@MainActor
private enum PaletteKeycapRenderer {
    static func drawKeycap(_ text: String, in rect: CGRect, isOnTint: Bool, theme: KeelTheme) {
        let fill = isOnTint ? NSColor.white.withAlphaComponent(0.20) : theme.controlSubtleFill
        let border = isOnTint ? NSColor.white.withAlphaComponent(0.35) : theme.line
        let fg = isOnTint ? NSColor.white : theme.glassSecondaryInk
        KeelDrawing.fillRoundedRect(rect, radius: 4, color: fill)
        KeelDrawing.strokeRoundedRect(rect, radius: 4, lineWidth: 0.75, color: border)
        KeelTypography.drawSingleLine(
            text,
            in: rect,
            font: KeelTypography.systemFont(ofSize: 10.5, weight: .medium, tabularDigits: false),
            color: fg,
            alignment: .center
        )
    }
}

@MainActor
private final class PaletteGroupCaptionView: KeelFlippedView, KeelThemeable {
    let title: String
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(title: String, theme: KeelTheme) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func draw(_ dirtyRect: NSRect) {
        let align: NSTextAlignment = (theme.layoutDirection == .rightToLeft) ? .right : .left
        KeelTypography.drawSingleLine(
            title,
            in: CGRect(x: 8, y: 6, width: max(0, bounds.width - 16), height: 16),
            font: KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false),
            color: theme.muted,
            alignment: align
        )
    }
}

@MainActor
private final class PaletteEmptyResultView: KeelFlippedView, KeelThemeable {
    let text: String
    var theme: KeelTheme { didSet { needsDisplay = true } }

    init(text: String, theme: KeelTheme) {
        self.text = text
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        let attributes = KeelTypography.attributes(style: .body, color: theme.glassSecondaryInk, lineBreakMode: .byWordWrapping)
        let room = CGSize(width: width - 20, height: .greatestFiniteMagnitude)
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        return ceil((text as NSString).boundingRect(with: room, options: options, attributes: attributes).height) + 24
    }

    override func draw(_ dirtyRect: NSRect) {
        let align: NSTextAlignment = (theme.layoutDirection == .rightToLeft) ? .right : .left
        KeelTypography.drawWrapped(
            text,
            in: bounds.insetBy(dx: 10, dy: 12),
            style: .body,
            color: theme.glassSecondaryInk,
            alignment: align
        )
    }
}

/// Typed-order confirmation card inside the `⌘K` Command Palette (`palette-typed-order-dark.png`, `palette.html` `.pal-ord`).
@MainActor
private final class PaletteOrderCardRowView: KeelFlippedView, KeelThemeable {
    let row: PaletteRow
    let card: PaletteOrderCard
    let isHighlighted: Bool
    var theme: KeelTheme {
        didSet {
            for btn in actionButtons { btn.theme = theme }
            needsDisplay = true
        }
    }

    private let onHover: (String) -> Void
    private let onSelectCard: (PaletteRow) -> Void
    private var actionButtons: [KeelButton] = []
    private var trackingAreaRef: NSTrackingArea?

    init(
        row: PaletteRow,
        card: PaletteOrderCard,
        isHighlighted: Bool,
        theme: KeelTheme,
        onHover: @escaping (String) -> Void,
        onSelectCard: @escaping (PaletteRow) -> Void,
        onSelectButton: @escaping (PaletteButton) -> Void
    ) {
        self.row = row
        self.card = card
        self.isHighlighted = isHighlighted
        self.theme = theme
        self.onHover = onHover
        self.onSelectCard = onSelectCard
        super.init(frame: .zero)

        for spec in card.buttons {
            let role: KeelButtonRole = (spec.id == "ticket") ? .primary : .standard
            let btn = KeelButton(
                title: spec.title,
                role: role,
                size: .small,
                isEnabled: spec.isEnabled,
                disabledReason: spec.disabledReason,
                theme: theme,
                onAction: { onSelectButton(spec) }
            )
            addSubview(btn)
            actionButtons.append(btn)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(
            ([card.summary] + card.facts.map { "\($0.label) \($0.value)" } + card.lines.map(\.text) + [card.note])
                .filter { !$0.isEmpty }.joined(separator: ", ")
        )
    }

    override func accessibilityPerformPress() -> Bool {
        onSelectCard(row)
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        var h: CGFloat = 10 + 24 // top padding + header
        h += CGFloat(card.facts.count) * 20
        let lineW = max(80, width - 20 - 20)
        let attrs = KeelTypography.attributes(style: .callout, color: theme.muted, lineBreakMode: .byWordWrapping)
        for line in card.lines {
            let box = (line.text as NSString).boundingRect(
                with: CGSize(width: lineW, height: 120),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: attrs
            )
            h += max(18, ceil(box.height) + 3)
        }
        if !card.buttons.isEmpty {
            h += 8 + 24
        }
        return h + 10
    }

    override func layout() {
        super.layout()
        guard !actionButtons.isEmpty else { return }
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let btnY = bounds.height - 10 - 22
        var cursorX: CGFloat = isRTL ? (bounds.width - 10) : 10
        for btn in actionButtons {
            let bw = max(72, btn.intrinsicContentSize.width)
            if isRTL {
                cursorX -= bw
                btn.frame = CGRect(x: cursorX, y: btnY, width: bw, height: 22)
                cursorX -= 8
            } else {
                btn.frame = CGRect(x: cursorX, y: btnY, width: bw, height: 22)
                cursorX += bw + 8
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    /// Only a pointer that moves chooses a row: one that lies still has new rows under it with every letter.
    override func mouseMoved(with event: NSEvent) {
        onHover(row.id)
    }

    override func mouseDown(with event: NSEvent) {
        onSelectCard(row)
    }

    override func draw(_ dirtyRect: NSRect) {
        var activeTheme = theme
        activeTheme.isWindowInactive = false

        if isHighlighted {
            KeelDrawing.fillRoundedRect(bounds, radius: 7, color: activeTheme.selectedRowOverlay)
        }

        let isRTL = (activeTheme.layoutDirection == .rightToLeft)
        let align: NSTextAlignment = isRTL ? .right : .left
        let padX: CGFloat = 10
        var y: CGFloat = 9

        // 1. `Buy` / `Sell` tag + bold order summary
        let tagModel = KeelTagModel(
            text: card.sideText,
            tone: card.side.map { $0 == .buy ? .rise : .fall } ?? .neutral,
            isCompact: false
        )
        let tagSize = KeelTagView.measuredSize(for: tagModel)
        let tagX: CGFloat = isRTL ? (bounds.width - padX - tagSize.width) : padX
        KeelTagView.draw(
            model: tagModel,
            in: CGRect(x: tagX, y: y + 1, width: tagSize.width, height: tagSize.height),
            theme: activeTheme
        )

        let sumX: CGFloat = isRTL ? padX : (padX + tagSize.width + 8)
        let sumW = max(40, bounds.width - padX * 2 - tagSize.width - 8)
        KeelTypography.drawSingleLine(
            card.summary,
            in: CGRect(x: sumX, y: y, width: sumW, height: 22),
            font: KeelTypography.systemFont(ofSize: 15, weight: .bold, tabularDigits: true),
            color: activeTheme.glassInk,
            alignment: align
        )
        y += 26

        // 2. `110 pt` label + value fact rows (`Order type`, `Time in force`, `Trading hours`, `Amount`, `Loss at the stop`)
        let labelW: CGFloat = 112
        let lblFont = KeelTypography.font(.body, emphasized: false, tabularDigits: false)
        let valFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)

        for fact in card.facts {
            let valColor: NSColor
            switch fact.tone {
            case .up: valColor = activeTheme.rise
            case .down: valColor = activeTheme.fall
            case .neutral: valColor = activeTheme.glassInk
            }
            let lx: CGFloat = isRTL ? (bounds.width - padX - labelW) : padX
            let vx: CGFloat = isRTL ? padX : (padX + labelW + 8)
            let vw = max(40, bounds.width - padX * 2 - labelW - 8)
            KeelTypography.drawSingleLine(fact.label, in: CGRect(x: lx, y: y, width: labelW, height: 20), font: lblFont, color: activeTheme.glassSecondaryInk, alignment: align)
            KeelTypography.drawSingleLine(fact.value, in: CGRect(x: vx, y: y, width: vw, height: 20), font: valFont, color: valColor, alignment: align)
            y += 20
        }

        // 3. Diagnostic / default assumption lines
        for line in card.lines {
            let lineColor: NSColor
            let iconName: String
            switch line.level {
            case .block:
                lineColor = activeTheme.danger
                iconName = "exclamationmark.triangle"
            case .warning:
                lineColor = activeTheme.warning
                iconName = "exclamationmark.triangle"
            case .info:
                lineColor = activeTheme.glassSecondaryInk
                iconName = "info.circle"
            }
            let iconX: CGFloat = isRTL ? (bounds.width - padX - 13) : padX
            KeelDrawing.drawSymbol(
                named: iconName,
                in: CGRect(x: iconX, y: y + 2, width: 13, height: 13),
                pointSize: 11.5,
                color: lineColor
            )
            let tx: CGFloat = isRTL ? padX : (padX + 19)
            let tw = max(40, bounds.width - padX * 2 - 19)
            let used = KeelTypography.drawWrapped(
                line.text,
                in: CGRect(x: tx, y: y + 1, width: tw, height: 90),
                style: .callout,
                color: lineColor,
                alignment: align
            )
            y += max(18, used + 3)
        }

        // 4. `"Nothing is sent from here."` beside `[Open Ticket]` & `[Review…]`
        if !actionButtons.isEmpty && !card.note.isEmpty {
            let btnY = bounds.height - 10 - 22
            if let lastBtn = actionButtons.last {
                let noteX = isRTL ? padX : (lastBtn.frame.maxX + 10)
                let noteW = isRTL ? max(0, lastBtn.frame.minX - 10 - padX) : max(0, bounds.width - padX - noteX)
                KeelTypography.drawSingleLine(
                    card.note,
                    in: CGRect(x: noteX, y: btnY, width: noteW, height: 22),
                    font: KeelTypography.font(.callout),
                    color: activeTheme.glassSecondaryInk,
                    alignment: align
                )
            }
        }
    }
}

@MainActor
private final class PaletteStandardRowView: KeelFlippedView, KeelThemeable {
    let row: PaletteRow
    let isHighlighted: Bool
    var theme: KeelTheme {
        didSet {
            for btn in miniButtons { btn.theme = theme }
            needsDisplay = true
        }
    }

    private let onHover: (String) -> Void
    private let onSelectRow: (PaletteRow) -> Void
    private var miniButtons: [KeelButton] = []
    private var trackingAreaRef: NSTrackingArea?

    init(
        row: PaletteRow,
        isHighlighted: Bool,
        theme: KeelTheme,
        onHover: @escaping (String) -> Void,
        onSelectRow: @escaping (PaletteRow) -> Void,
        onSelectButton: @escaping (PaletteButton) -> Void
    ) {
        self.row = row
        self.isHighlighted = isHighlighted
        self.theme = theme
        self.onHover = onHover
        self.onSelectRow = onSelectRow
        super.init(frame: .zero)
        toolTip = row.disabledReason

        if isHighlighted && !row.buttons.isEmpty {
            for spec in row.buttons {
                let btn = KeelButton(
                    title: spec.title,
                    role: .standard,
                    size: .mini,
                    isEnabled: spec.isEnabled,
                    disabledReason: spec.disabledReason,
                    theme: theme,
                    onAction: { onSelectButton(spec) }
                )
                addSubview(btn)
                miniButtons.append(btn)
            }
        }
        setAccessibilityElement(true)
        setAccessibilityRole(row.action == nil ? .staticText : .button)
        setAccessibilityEnabled(row.isEnabled)
        setAccessibilityLabel(
            [row.symbol, row.title, row.subtitle, row.kindText, row.heldText, row.shortcut]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        )
        setAccessibilityHelp(row.disabledReason)
    }

    override func accessibilityPerformPress() -> Bool {
        guard row.isEnabled else { return false }
        onSelectRow(row)
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        guard !miniButtons.isEmpty else { return }
        let isRTL = (theme.layoutDirection == .rightToLeft)
        var cursorX: CGFloat = isRTL ? 8 : (bounds.width - 8)
        let iter = isRTL ? miniButtons : Array(miniButtons.reversed())
        for btn in iter {
            let bw = btn.intrinsicContentSize.width
            if isRTL {
                btn.frame = CGRect(x: cursorX, y: 5, width: bw, height: 18)
                cursorX += bw + 4
            } else {
                cursorX -= bw
                btn.frame = CGRect(x: cursorX, y: 5, width: bw, height: 18)
                cursorX -= 4
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    /// Only a pointer that moves chooses a row: one that lies still has new rows under it with every letter.
    override func mouseMoved(with event: NSEvent) {
        onHover(row.id)
    }

    override func mouseDown(with event: NSEvent) {
        onSelectRow(row)
    }

    override func draw(_ dirtyRect: NSRect) {
        var activeTheme = theme
        activeTheme.isWindowInactive = false

        let isSelected = isHighlighted && row.isEnabled
        if isSelected {
            KeelDrawing.fillRoundedRect(bounds, radius: 6, color: activeTheme.tint)
        } else if isHighlighted {
            KeelDrawing.fillRoundedRect(bounds, radius: 6, color: activeTheme.hoverOverlay)
        }

        let alpha: CGFloat = row.isEnabled || row.isExample ? 1.0 : 0.48
        let primaryFg = (isSelected ? activeTheme.onTint : activeTheme.glassInk).withAlphaComponent(alpha)
        let secondaryFg = (isSelected ? activeTheme.onTint.withAlphaComponent(0.85) : activeTheme.glassSecondaryInk).withAlphaComponent(alpha)

        var leadX: CGFloat = 8
        var trailX: CGFloat = bounds.width - 8

        if !miniButtons.isEmpty, let firstBtn = miniButtons.first {
            trailX = firstBtn.frame.minX - 8
        } else if let shortcut = row.shortcut, !shortcut.isEmpty {
            let capW = max(22, CGFloat(shortcut.count) * 11 + 8)
            trailX -= capW
            PaletteKeycapRenderer.drawKeycap(
                shortcut,
                in: CGRect(x: trailX, y: 6, width: capW, height: 16),
                isOnTint: isSelected,
                theme: activeTheme
            )
            trailX -= 8
        }

        if let kindText = row.kindText, !kindText.isEmpty {
            let km = KeelTagModel(text: kindText, tone: .scannerIB, isCompact: true)
            let ks = KeelTagView.measuredSize(for: km)
            trailX -= ks.width
            KeelTagView.draw(
                model: km,
                in: CGRect(x: trailX, y: 6, width: ks.width, height: ks.height),
                theme: activeTheme,
                isOnFocusedSelectedRow: isSelected
            )
            trailX -= 6
        }

        if let heldText = row.heldText, !heldText.isEmpty {
            let hm = KeelTagModel(text: heldText, tone: .neutral, isCompact: true)
            let hs = KeelTagView.measuredSize(for: hm)
            trailX -= hs.width
            KeelTagView.draw(
                model: hm,
                in: CGRect(x: trailX, y: 6, width: hs.width, height: hs.height),
                theme: activeTheme,
                isOnFocusedSelectedRow: isSelected
            )
            trailX -= 6
        }

        if let subtitle = row.subtitle, !subtitle.isEmpty {
            let subFont = KeelTypography.font(.callout)
            let sw = min(230, KeelTypography.measureSingleLine(subtitle, font: subFont).width)
            trailX -= sw
            KeelTypography.drawSingleLine(
                subtitle,
                in: CGRect(x: trailX, y: 0, width: sw + 2, height: bounds.height),
                font: subFont,
                color: secondaryFg,
                alignment: .right
            )
            trailX -= 8
        }

        if let sym = row.symbol, !sym.isEmpty {
            let symFont = KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false)
            let symW = max(48, KeelTypography.measureSingleLine(sym, font: symFont).width + 4)
            KeelTypography.drawSingleLine(
                sym,
                in: CGRect(x: leadX, y: 0, width: symW, height: bounds.height),
                font: symFont,
                color: primaryFg,
                alignment: .left
            )
            leadX += symW + 6
        }

        let titleFont: NSFont = row.isExample
            ? KeelTypography.font(.monospaced)
            : KeelTypography.font(.body)
        if trailX > leadX {
            KeelTypography.drawSingleLine(
                row.title,
                in: CGRect(x: leadX, y: 0, width: trailX - leadX, height: bounds.height),
                font: titleFont,
                color: primaryFg,
                alignment: .left
            )
        }
    }
}
