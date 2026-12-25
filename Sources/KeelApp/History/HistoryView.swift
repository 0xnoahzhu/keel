import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The page `History`: every stock ever traded, what it earned and what its commissions came to, the curve of it, and every single trade
/// (`PLAN.md` `A59`, `page-history` in `design/mockup-src/Q-Peek.src.html`).
@MainActor
final class HistoryView: KeelGroundView, KeelThemeable {
    enum Content: Equatable {
        case trades
        /// Nothing is imported, and nothing was traded today.
        case empty
        case unreadable
        /// The database is being read for the first time.
        case nothingYet
    }

    static let statementsPopoverId = "history.statements"
    static let periodPopoverId = "history.period"
    static let accountPopoverId = "history.account"

    var theme: KeelTheme {
        didSet {
            for part in [search, importButton, cardButton, periodButton, accountButton, firstDayGlass, lastDayGlass, statementsButton, emptyButton, markChip, stockHead, tradeHead, tiles, curve] as [any KeelThemeable] {
                part.theme = theme
            }
            quietLine?.theme = theme
            stocks.theme = theme
            table.theme = theme
            stockScroll.applyKeelTheme(theme)
            tradeScroll.applyKeelTheme(theme)
            for field in [firstDay, lastDay] { field.textColor = theme.glassInk }
            needsDisplay = true
        }
    }

    var onImport: (() -> Void)?
    var onMakeCard: (() -> Void)?
    /// A period was chosen with the keys of the pop-up button.
    var onPeriod: ((String) -> Void)?
    var onPeriodMenu: ((CGRect) -> Void)?
    var onFirstDay: ((TradeDate) -> Void)?
    var onLastDay: ((TradeDate) -> Void)?
    var onStatements: ((CGRect) -> Void)?
    var onQuery: ((String) -> Void)?
    var onQueryInsteadOfStock: ((String) -> Void)?
    /// An account was chosen with the keys of the pop-up button.
    var onAccount: ((String) -> Void)?
    var onAccountMenu: ((CGRect) -> Void)?
    var onDrop: ((URL) -> Void)?
    var onLayout: (() -> Void)?

    let search: KeelSearchField
    let periodButton: KeelPopUpButton
    /// Only when more than one account has trades.
    let accountButton: KeelPopUpButton
    let firstDay: NSDatePicker, lastDay: NSDatePicker
    let firstDayGlass: KeelFieldGlassView, lastDayGlass: KeelFieldGlassView
    /// The days marked in the curve, with the cross that takes the mark away.
    let markChip: HistoryMarkChip
    let statementsButton: KeelPullDownButton
    let importButton: KeelButton
    let cardButton: KeelButton
    let emptyButton: KeelButton
    let stockHead: HistoryHeadView, tradeHead: HistoryHeadView
    let stocks = HistoryStocksTableView()
    let table = HistoryTableView()
    let stockScroll = KeelScrollView(), tradeScroll = KeelScrollView()
    let tiles: HistoryTilesView
    let curve: HistoryCurveView
    /// That a statement is being read; its result comes out of the bell (A124).
    private(set) var quietLine: KeelQuietLineView?
    private(set) var content = Content.nothingYet
    private(set) var model: HistoryViewModel?
    private var localizer: Localizer
    /// Whose trades these are, when they are not of the account of the login.
    private(set) var accountLine: String?
    private(set) var accountLineRect = CGRect.zero
    private var isReading = false
    private var isFileOver = false { didSet { needsDisplay = true } }
    private(set) var firstDayRect = CGRect.zero, lastDayRect = CGRect.zero
    private var toRect = CGRect.zero, footRect = CGRect.zero
    private var bodyTop: CGFloat = 0
    private(set) var showsStocks = true
    private var typedQuery = ""

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        let firstPicker = HistoryDatePicker()
        let lastPicker = HistoryDatePicker()
        firstDay = firstPicker
        lastDay = lastPicker
        firstDayGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, theme: theme)
        lastDayGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, theme: theme)
        search = KeelSearchField(theme: theme)
        search.textSize = 12
        periodButton = KeelPopUpButton(options: [], size: .largeCapsule, theme: theme)
        periodButton.titleSize = 12
        accountButton = KeelPopUpButton(options: [], size: .largeCapsule, theme: theme)
        accountButton.titleSize = 12
        markChip = HistoryMarkChip(theme: theme)
        statementsButton = KeelPullDownButton(title: "", style: .plain, size: .largeCapsule, theme: theme)
        statementsButton.titleSize = 12
        importButton = KeelButton(title: "", size: .largeCapsule, theme: theme)
        importButton.titleSize = 12
        cardButton = KeelButton(title: "", size: .largeCapsule, theme: theme)
        cardButton.titleSize = 12
        emptyButton = KeelButton(title: "", role: .primary, size: .medium, theme: theme)
        stockHead = HistoryHeadView(theme: theme)
        tradeHead = HistoryHeadView(theme: theme)
        tiles = HistoryTilesView(theme: theme)
        curve = HistoryCurveView(theme: theme)
        super.init(frame: .zero)
        clipsToBounds = true
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        // From left to right and from top to bottom, as Tab goes.
        for part in [search, periodButton, accountButton, firstDayGlass, firstDay, lastDayGlass, lastDay, markChip, statementsButton, cardButton, importButton, emptyButton, stockHead] as [NSView] { addSubview(part) }
        prepare(stockScroll, stocks)
        for part in [tiles, curve, tradeHead] as [NSView] { addSubview(part) }
        prepare(tradeScroll, table)
        tradeScroll.hasHorizontalScroller = true
        stocks.theme = theme
        table.theme = theme
        for (picker, glass) in [(firstPicker, firstDayGlass), (lastPicker, lastDayGlass)] {
            picker.datePickerStyle = .textField
            picker.datePickerElements = .yearMonthDay
            picker.calendar = Calendar(identifier: .gregorian)
            picker.timeZone = TradeDate.easternTimeZone
            picker.isBordered = false
            picker.drawsBackground = false
            picker.focusRingType = .none
            picker.textColor = theme.glassInk
            picker.target = self
            picker.action = #selector(didChooseDay)
            picker.onFocusChanged = { [weak glass] focused in
                glass?.isFocused = focused
            }
        }
        connect()
        StatementDrop.register(self)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func prepare(_ scroll: NSScrollView, _ rows: HistoryRowsTableView) {
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = rows
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
    }

    private func connect() {
        search.onTextChanged = { [weak self] in self?.query($0) }
        search.onCancel = { [weak self] in self?.clearSearch() }
        search.onSubmit = { [weak self] _ in self?.takeKeyboardFromSearch() }
        search.onMoveInResults = { [weak self] step in
            guard step > 0 else { return false }
            self?.takeKeyboardFromSearch()
            return true
        }
        periodButton.onSelect = { [weak self] in self?.onPeriod?($0) }
        periodButton.onOpenCustomMenu = { [weak self] _ in
            guard let self else { return }
            self.onPeriodMenu?(self.periodButton.frame)
        }
        accountButton.onSelect = { [weak self] in self?.onAccount?($0) }
        accountButton.onOpenCustomMenu = { [weak self] _ in
            guard let self else { return }
            self.onAccountMenu?(self.accountButton.frame)
        }
        statementsButton.onPress = { [weak self] _ in
            guard let self else { return }
            self.onStatements?(self.statementsButton.frame)
        }
        importButton.onAction = { [weak self] in self?.onImport?() }
        cardButton.onAction = { [weak self] in self?.onMakeCard?() }
        emptyButton.onAction = { [weak self] in self?.onImport?() }
        stocks.makeCells = { [weak self] row in self?.model.map { HistoryStocksTableView.cells(of: $0.stocks[row]) } ?? [] }
        table.makeCells = { [weak self] row in
            guard let self, let model = self.model else { return [] }
            return self.table.cells(of: model.row(row))
        }
        table.help = { [weak self] row, column in
            guard let self, let row = self.model?.row(row) else { return nil }
            return switch HistoryPageState.TradeColumn(rawValue: column) {
            case .date: row.wholeTime
            case .symbol: row.instrument
            case .realized: row.realized == KeelFormat.emDash ? nil : self.localizer.string("history.realizedTip")
            default: nil
            }
        }
    }

    /// The heads go along with the columns.
    @objc private func didScroll() {
        stockHead.offset = stockScroll.contentView.bounds.minX
        tradeHead.offset = tradeScroll.contentView.bounds.minX
        table.needsDisplay = true
    }

    @objc private func didChooseDay(_ field: NSDatePicker) {
        let day = TradeDate(easternCalendarDateOf: field.dateValue)
        if field === firstDay { onFirstDay?(day) } else { onLastDay?(day) }
    }

    /// Command-F: the keyboard goes into the field of the page. `false` while the page has nothing to search.
    func takeKeyboardToSearch() -> Bool {
        guard content == .trades, window != nil else { return false }
        search.takeKeyboard()
        return true
    }

    private func takeKeyboardFromSearch() { (showsStocks ? stocks : table).takeKeyboard() }

    /// Without the list of stocks the field says whose figures the page shows; its x leads back to all of them.
    private var stockInField: String? {
        guard !showsStocks, content == .trades, let model, let stock = model.state.stock else { return nil }
        return model.stocks.first { $0.symbol == stock }?.name ?? stock
    }

    private func query(_ text: String) {
        if stockInField != nil { onQueryInsteadOfStock?(text) } else { onQuery?(text) }
    }

    private func syncSearch() {
        let text = stockInField ?? typedQuery
        if search.text != text { search.text = text }
    }

    /// Esc in the field: first the text goes, then the keyboard goes to the trades.
    private func clearSearch() {
        if !search.text.isEmpty {
            search.text = ""
            query("")
        } else {
            table.takeKeyboard()
        }
    }

    // MARK: Contents

    func show(_ store: KeelStore) {
        let history = store.tradeHistory
        localizer = store.localizer
        setAccessibilityLabel(localizer.string("page.history"))
        let next = history.viewModel(localizer: localizer), isNew = model?.isSame(as: next) != true
        model = next
        isReading = history.isReading

        search.placeholder = localizer.string("history.search")
        search.setAccessibilityLabel(localizer.string("history.search.label"))
        typedQuery = history.query
        importButton.title = localizer.string("import.button")
        cardButton.title = localizer.string("cards.menu")
        cardButton.toolTip = localizer.string("history.card.tip")
        emptyButton.title = localizer.string("import.button")
        showPeriod(next)
        markChip.show(next.markedText, help: localizer.string("history.mark.off"))
        statementsButton.title = next.periodText
        statementsButton.toolTip = localizer.string("history.statements.tip")
        statementsButton.setAccessibilityLabel([localizer.string("history.statements.tip"), next.periodText].spokenList())
        statementsButton.setAccessibilityExpanded(store.overlays.popover?.id == Self.statementsPopoverId)

        stocks.setAccessibilityLabel(localizer.string("history.stocks.label"))
        table.setAccessibilityLabel(localizer.string("history.tile.trades"))
        tiles.setAccessibilityLabel(localizer.string("history.col.realized"))
        tiles.show(next.tiles)
        curve.show(next, isNew: isNew)
        let stock = history.page.stock
        stocks.show(count: next.stocks.count, note: nil, isNew: isNew, chosen: next.stocks.firstIndex { $0.symbol == stock })
        table.longestQuantity = next.longestQuantity
        table.namesOptions = next.namesOptions
        table.show(count: next.rowCount, note: next.missingText, isNew: isNew, chosen: store.selection.flatMap(next.row))
        // What IB has said about a symbol meanwhile.
        for list in [stocks, table] as [NSView] { list.needsDisplay = true }

        content = history.shown.isUnreadable ? .unreadable : history.revision == 0 ? .nothingYet : next.hasNothing ? .empty : .trades
        let hasTrades = content == .trades
        syncSearch()
        for part in [search, periodButton, importButton, cardButton, tiles, curve, stockHead, tradeHead, stockScroll, tradeScroll] as [NSView] { part.hide(!hasTrades) }
        let hideDates = !hasTrades || next.dates == nil
        for field in [firstDay, lastDay] { field.hide(hideDates) }
        for glass in [firstDayGlass, lastDayGlass] {
            glass.hide(hideDates)
            if hideDates { glass.isFocused = false }
        }
        showAccount(history.accountViewModel(localizer: localizer), hasTrades: hasTrades)
        markChip.hide(!hasTrades || next.marked == nil)
        emptyButton.isHidden = content != .empty
        syncNoteBar()
        needsLayout = true
        needsDisplay = true
    }

    private func showPeriod(_ model: HistoryViewModel) {
        let options = model.choices.map { KeelMenuChoiceOption(id: $0.id, title: $0.isChosen ? model.periodTitle : $0.title) }
        if periodButton.options != options { periodButton.options = options }
        let chosen = model.choices.first(where: \.isChosen)?.id
        if periodButton.selectedId != chosen { periodButton.selectedId = chosen }
        periodButton.setAccessibilityLabel(localizer.string("history.per.label"))
        guard let dates = model.dates else { return }
        let locale = Locale(identifier: localizer.language == .english ? "en_US" : "zh_Hans_CN")
        for (field, day, label) in [(firstDay, dates.first, "history.per.from"), (lastDay, dates.last, "history.per.to")] {
            if field.locale != locale { field.locale = locale }
            field.font = KeelTypography.font(.callout, tabularDigits: true)
            // No first and last day for the field itself: it would change the first digit of a month before the second one is typed.
            // The day somebody is typing is not taken away.
            if TradeDate(easternCalendarDateOf: field.dateValue) != day { field.dateValue = day.easternDate(minuteOfDay: 720) }
            field.setAccessibilityLabel(localizer.string(label))
            field.cell?.setAccessibilityLabel(localizer.string(label))
        }
    }

    private func showAccount(_ account: HistoryAccountViewModel, hasTrades: Bool) {
        let options = account.choices.map { KeelMenuChoiceOption(id: $0.id, title: $0.title) }, chosen = account.choices.first(where: \.isShown)
        if accountButton.options != options { accountButton.options = options }
        if accountButton.selectedId != chosen?.id { accountButton.selectedId = chosen?.id }
        accountButton.setAccessibilityLabel(localizer.format("account.button.label", chosen?.title ?? ""))
        accountButton.hide(!hasTrades || options.isEmpty)
        accountLine = hasTrades ? account.line : nil
    }

    private func syncNoteBar() {
        KeelQuietLineView.sync(&quietLine, text: isReading ? localizer.string("import.reading") : nil, in: self, theme: theme)
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let edge: CGFloat = 14, barHeight = KeelTypography.lineHeight(44), end = bounds.width - edge
        var y: CGFloat = 0
        if content == .trades { y = layBar(edge: edge, end: end, barHeight: barHeight) } else { statementsButton.isHidden = true }

        accountLineRect = .zero
        if let accountLine {
            // All of it, in a second line where the page is narrow.
            let width = bounds.width - edge * 2 - 22, font = KeelTypography.font(.callout, tabularDigits: true)
            let height = ceil((accountLine as NSString).boundingRect(
                with: CGSize(width: width, height: 200), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]
            ).height)
            accountLineRect = CGRect(x: edge + 22, y: y, width: width, height: height)
            y += height + 10
        }
        for bar in [quietLine].compactMap(\.self) {
            let width = bounds.width - edge * 2, height = bar.preferredHeight(forWidth: width)
            bar.frame = CGRect(x: edge, y: y + (content == .trades ? 0 : 8), width: width, height: height)
            y = bar.frame.maxY + 8
        }
        bodyTop = y
        let button = emptyButton.intrinsicContentSize
        emptyButton.frame = CGRect(
            x: (messageRect.midX - button.width / 2).rounded(), y: PageMessage.top(in: messageRect, hasButton: true) + PageMessage.buttonDrop,
            width: button.width, height: button.height
        )
        if content == .trades { layBody(CGRect(x: edge, y: y, width: max(0, bounds.width - edge * 2), height: max(0, bounds.height - y))) }
        onLayout?()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil {
            firstDayGlass.isFocused = false
            lastDayGlass.isFocused = false
        }
    }

    /// Clicking anywhere inside either 28 pt date field box reaches its date picker.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        if !firstDay.isHidden, firstDayRect.contains(local) { return firstDay }
        if !lastDay.isHidden, lastDayRect.contains(local) { return lastDay }
        return super.hitTest(point)
    }

    /// The bar above the page. What does not fit beside the docked preview goes into the next row; first the statements give way.
    private func layBar(edge: CGFloat, end: CGFloat, barHeight: CGFloat) -> CGFloat {
        let rowStep = barHeight - 8
        var x = edge, y: CGFloat = 0
        func place(_ part: NSView, width: CGFloat, height: CGFloat, gap: CGFloat = 8) {
            if x + width > end, x > edge {
                x = edge
                y += rowStep
            }
            part.frame = CGRect(x: x, y: y + (barHeight - height) / 2, width: width, height: height)
            x += width + gap
        }
        place(search, width: KeelTypography.columnWidth(120), height: search.intrinsicContentSize.height)
        let period = periodButton.intrinsicContentSize
        place(periodButton, width: period.width, height: period.height)
        if !accountButton.isHidden {
            let account = accountButton.intrinsicContentSize
            place(accountButton, width: account.width, height: account.height)
        }
        if !firstDay.isHidden {
            let boxSize = CGSize(width: KeelTypography.columnWidth(138), height: KeelMetrics.controlHeightLarge)
            let pickerH = min(boxSize.height, KeelTypography.lineHeight(18))
            let inset = KeelFieldGlassView.textFieldFrameInset(forHeight: boxSize.height)
            let word = ceil(KeelTypography.measureSingleLine(localizer.string("history.per.between"), font: KeelTypography.font(.callout)).width) + 18 // 9 on both sides of the glass fields
            // Both dates stay in one row.
            if x + boxSize.width * 2 + word > end, x > edge {
                x = edge
                y += rowStep
            }
            // AppKit's borderless `NSDatePicker` draws its digits ~1 pt above its frame center; nudge +1 pt to center ink inside the capsule.
            firstDayRect = CGRect(x: x, y: y + (barHeight - boxSize.height) / 2, width: boxSize.width, height: boxSize.height)
            if firstDayGlass.frame != firstDayRect { firstDayGlass.frame = firstDayRect }
            firstDay.frame = CGRect(x: firstDayRect.minX + inset, y: (firstDayRect.midY - pickerH / 2).rounded() + 1, width: max(0, boxSize.width - inset * 2), height: pickerH)
            x += boxSize.width
            toRect = CGRect(x: x, y: y, width: word, height: barHeight)
            x += word
            lastDayRect = CGRect(x: x, y: y + (barHeight - boxSize.height) / 2, width: boxSize.width, height: boxSize.height)
            if lastDayGlass.frame != lastDayRect { lastDayGlass.frame = lastDayRect }
            lastDay.frame = CGRect(x: lastDayRect.minX + inset, y: (lastDayRect.midY - pickerH / 2).rounded() + 1, width: max(0, boxSize.width - inset * 2), height: pickerH)
            x += boxSize.width + 8
        } else {
            firstDayRect = .zero
            lastDayRect = .zero
        }
        if !markChip.isHidden { place(markChip, width: markChip.intrinsicContentSize.width, height: markChip.intrinsicContentSize.height) }

        // From the right edge: Import Statement…, Make Card…, then what the statements cover.
        let buttons = [importButton, cardButton]
        if x + buttons.reduce(8, { $0 + $1.intrinsicContentSize.width }) > end, x > edge {
            x = edge
            y += rowStep
        }
        var right = end
        for button in buttons {
            let size = button.intrinsicContentSize
            button.frame = CGRect(x: right - size.width, y: y + (barHeight - size.height) / 2, width: size.width, height: size.height)
            right -= size.width + 8
        }
        let cover = statementsButton.intrinsicContentSize
        statementsButton.isHidden = model?.statements.isEmpty != false || right - cover.width < x
        statementsButton.frame = CGRect(x: right - cover.width, y: y + (barHeight - cover.height) / 2, width: cover.width, height: cover.height)
        return y + barHeight
    }

    private func layBody(_ body: CGRect) {
        // The stocks and the column Amount give way first when it gets narrow; the figures stay whole.
        let gap: CGFloat = 26, least = table.smallestWidth(withAmount: false, localizer: localizer) + 2, usual = KeelTypography.columnWidth(326)
        let left = min(usual, body.width - gap - least)
        showsStocks = left >= HistoryStocksTableView.smallestWidth
        for part in [stockHead, stockScroll] as [NSView] { part.hide(!showsStocks) }
        syncSearch()
        var right = body
        let headHeight = KeelTypography.lineHeight(26)
        if showsStocks {
            let footHeight = KeelTypography.lineHeight(26)
            stockHead.frame = CGRect(x: body.minX, y: body.minY, width: left, height: headHeight)
            stockScroll.frame = CGRect(x: body.minX, y: stockHead.frame.maxY, width: left, height: max(0, body.height - headHeight - footHeight))
            footRect = CGRect(x: body.minX, y: stockScroll.frame.maxY, width: left, height: footHeight)
            fit(stockScroll) { self.stocks.fit(width: $0, localizer: self.localizer) }
            right = CGRect(x: body.minX + left + gap, y: body.minY, width: body.width - left - gap, height: body.height)
        }
        tiles.frame = CGRect(x: right.minX, y: right.minY, width: right.width, height: tiles.height(forWidth: right.width))
        // A low window keeps rows of trades in sight.
        let curveHeight = min(176, max(104, (right.height * 0.28).rounded()))
        curve.frame = CGRect(x: right.minX, y: tiles.frame.maxY + 10, width: right.width, height: curveHeight)
        tradeHead.frame = CGRect(x: right.minX, y: curve.frame.maxY + 10, width: right.width, height: headHeight)
        tradeScroll.frame = CGRect(x: right.minX, y: tradeHead.frame.maxY, width: right.width, height: max(0, right.maxY - tradeHead.frame.maxY))
        fit(tradeScroll) { width in
            self.table.fit(width: width, localizer: self.localizer)
        }
        let page = model?.state ?? HistoryPageState()
        stockHead.show(stocks.columns, sortedBy: page.stockOrder.column.rawValue, isAscending: page.stockOrder.isAscending, localizer: localizer)
        tradeHead.show(table.columns, sortedBy: page.tradeOrder.column.rawValue, isAscending: page.tradeOrder.isAscending, localizer: localizer)
    }

    /// Whether a scroll bar takes room is known only when the rows are there.
    private func fit(_ scroll: NSScrollView, _ lay: (CGFloat) -> Void) {
        for _ in 0..<3 {
            let free = scroll.contentSize.width
            lay(free)
            scroll.reflectScrolledClipView(scroll.contentView)
            scroll.tile()
            if scroll.contentSize.width == free { break }
        }
    }

    private var messageRect: CGRect { CGRect(x: 0, y: bodyTop, width: bounds.width, height: max(0, bounds.height - bodyTop)) }

    // MARK: Drawing

    private var emptyRect: CGRect {
        let note = model?.missingText == nil ? 0 : KeelTypography.lineHeight(HistoryTableView.height)
        return CGRect(x: tradeScroll.frame.minX + 8, y: tradeScroll.frame.minY + note + 16, width: tradeScroll.frame.width - 16, height: KeelTypography.lineHeight(20))
    }

    override var ground: NSColor { theme.background }

    override var lines: [KeelGroundLine] {
        guard content == .trades, showsStocks else { return [] }
        return [KeelGroundLine(CGRect(x: stockScroll.frame.maxX + 11, y: bodyTop, width: 1, height: bounds.height - bodyTop - 10), theme.line)]
    }

    override var paintedParts: [CGRect] {
        // The ring that says a file can be let go here.
        if isFileOver { return [bounds] }
        return switch content {
        case .nothingYet: []
        case .unreadable: [PageMessage.words(in: messageRect, hasButton: false)]
        case .empty: [PageMessage.words(in: messageRect, hasButton: true)]
        case .trades: [CGRect(x: 0, y: 0, width: bounds.width, height: bodyTop)] + (showsStocks ? [footRect] : []) + (model?.emptyText == nil ? [] : [emptyRect])
        }
    }

    override func paint(_ dirtyRect: CGRect) {
        switch content {
        case .nothingYet: break
        case .unreadable: message("history.unreadable.title", "history.unreadable.text", hasButton: false)
        case .empty: message("history.empty.title", "history.empty.text", hasButton: true)
        case .trades:
            let small = KeelTypography.font(.callout, tabularDigits: false)
            if let accountLine {
                KeelDrawing.drawSymbol(
                    named: "info.circle", in: CGRect(x: accountLineRect.minX - 20, y: accountLineRect.minY, width: 14, height: 15), pointSize: 12,
                    color: theme.muted
                )
                KeelTypography.drawWrapped(accountLine, in: accountLineRect, style: .callout, color: theme.muted)
            }
            if !firstDay.isHidden {
                KeelTypography.drawSingleLine(localizer.string("history.per.between"), in: toRect, font: small, color: theme.muted, alignment: .center)
            }
            if showsStocks {
                KeelTypography.drawSingleLine(
                    localizer.string("history.whatCounts"), in: footRect.insetBy(dx: 8, dy: 0), font: KeelTypography.font(.subheadline, tabularDigits: false),
                    color: theme.muted, alignment: .left
                )
            }
            if let text = model?.emptyText {
                KeelTypography.drawSingleLine(text, in: emptyRect, font: KeelTypography.font(.body, tabularDigits: false), color: theme.muted, alignment: .left)
            }
        }
        if isFileOver {
            let area = CGRect(x: 8, y: 4, width: bounds.width - 16, height: max(0, bounds.height - 12))
            KeelDrawing.strokeRoundedRect(area, radius: 10, lineWidth: 2, color: theme.tint)
        }
    }

    /// What is only drawn: the message of an empty page, whose trades these are, what counts, and that there is no trade.
    override func accessibilityChildren() -> [Any]? {
        func words(_ title: String, _ text: String) -> (String, CGRect) { ("\(localizer.string(title)). \(localizer.string(text))", messageRect) }
        let texts: [(String, CGRect)] = switch content {
        case .nothingYet: []
        case .unreadable: [words("history.unreadable.title", "history.unreadable.text")]
        case .empty: [words("history.empty.title", "history.empty.text")]
        case .trades: (accountLine.map { [($0, accountLineRect)] } ?? []) + (showsStocks ? [(localizer.string("history.whatCounts"), footRect)] : []) + (model?.emptyText.map { [($0, emptyRect)] } ?? [])
        }
        return texts.map { PageAccessibilityElement.make(label: $0.0, rect: $0.1, in: self) } + (super.accessibilityChildren() ?? [])
    }

    private func message(_ title: String, _ text: String, hasButton: Bool) {
        PageMessage.draw(title: localizer.string(title), text: localizer.string(text), in: messageRect, hasButton: hasButton, theme: theme)
    }

    // MARK: A File from Finder

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isFileOver = content != .unreadable && !isReading && StatementDrop.file(of: sender) != nil
        return isFileOver ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { isFileOver ? .copy : [] }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isFileOver = false }

    override func draggingEnded(_ sender: any NSDraggingInfo) { isFileOver = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isFileOver, let file = StatementDrop.file(of: sender) else { return false }
        isFileOver = false
        onDrop?(file)
        return true
    }
}

/// Borderless `NSDatePicker` that reports keyboard focus to its `KeelFieldGlassView` and never drags the window.
@MainActor
private final class HistoryDatePicker: NSDatePicker {
    var onFocusChanged: ((Bool) -> Void)?

    override var mouseDownCanMoveWindow: Bool { false }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChanged?(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { onFocusChanged?(false) }
        return ok
    }
}

/// `"Jul 7 – Aug 4, 2026"` with a cross: the days marked in the curve (`A143`: single capsule `KeelGlassBody`).
@MainActor
final class HistoryMarkChip: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            glassBody.theme = theme
            button.theme = theme
            glassBody.needsDisplay = true
        }
    }
    var onRemove: (() -> Void)?
    let glassBody: KeelGlassBody
    let button: HistoryMarkChipCloseButton
    private(set) var text = ""

    init(theme: KeelTheme) {
        self.theme = theme
        glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        button = HistoryMarkChipCloseButton(theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        glassBody.onDraw = { [weak self] rect in self?.drawContent(in: rect) }
        addSubview(glassBody)
        glassBody.contentView.addSubview(button)
        button.onAction = { [weak self] in self?.onRemove?() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func accessibilityChildren() -> [Any]? { [button] }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? HistoryMarkChip)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        button.keelAccessibilityScreenFrame().contains(screenPoint) ? button : self
    }

    func show(_ next: String?, help: String) {
        let nextText = next ?? ""
        if nextText != text {
            text = nextText
            setAccessibilityLabel(text)
            invalidateIntrinsicContentSize()
            glassBody.needsDisplay = true
        }
        button.accessibilityTitle = help
        button.toolTip = help
    }

    private var font: NSFont { KeelTypography.systemFont(ofSize: 12, tabularDigits: true) }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(KeelTypography.measureSingleLine(text, font: font).width) + 36, height: KeelMetrics.controlHeightLarge)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutParts()
    }

    override func layout() {
        super.layout()
        layoutParts()
    }

    private func layoutParts() {
        if glassBody.frame != bounds { glassBody.frame = bounds }
        let nextButton = CGRect(x: bounds.maxX - 24, y: (bounds.height - 20) / 2, width: 20, height: 20)
        if button.frame != nextButton { button.frame = nextButton }
    }

    private func drawContent(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        KeelTypography.drawSingleLine(
            text, in: CGRect(x: 11, y: 0, width: max(0, rect.width - 35), height: rect.height), font: font, color: theme.glassInk, alignment: .left
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        // Content draws on `glassBody`.
    }
}

/// Plain close `×` seated inside `HistoryMarkChip`'s single `KeelGlassBody` so there is never glass inside glass.
@MainActor
final class HistoryMarkChipCloseButton: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var accessibilityTitle: String = "" {
        didSet { setAccessibilityLabel(accessibilityTitle) }
    }

    var onAction: (() -> Void)?

    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.isPressed = false
            if clearHover { self.isHovered = false }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var acceptsFirstResponder: Bool { !isBeingClicked }
    override func accessibilityChildren() -> [Any]? { [] }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { needsDisplay = true }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { needsDisplay = true }
        return ok
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func mouseDown(with event: NSEvent) {
        isHovered = true
        isPressed = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard isPressed else { return }
        isHovered = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        isHovered = inside
        if wasPressed, inside, !isHiddenOrHasHiddenAncestor {
            onAction?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if [49, 36, 76].contains(event.keyCode) {
            if !event.isARepeat { onAction?() }
        } else {
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        onAction?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        let radius = min(bounds.width, bounds.height) * 0.5
        if !theme.isWindowInactive, isHovered || isPressed {
            let fill = (isPressed && isHovered) ? theme.glassPress : theme.glassHover
            KeelDrawing.fillRoundedRect(bounds, radius: radius, color: fill)
        }
        KeelDrawing.drawCross(in: bounds.insetBy(dx: 5, dy: 5), radius: 3.1, lineWidth: 1.1, color: theme.glassInk)
        if window?.firstResponder === self {
            KeelDrawing.drawFocusRing(bounds, radius: radius, color: theme.focusRing)
        }
    }
}
