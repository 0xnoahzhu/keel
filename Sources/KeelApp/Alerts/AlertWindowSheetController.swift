import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The `1180 × 636` New Alert window, also Edit Alert: an opaque sheet over the dimmed app (`⌥⌘A`, `ALERTS2.md`).
///
/// The store says which alert the window is about, `AlertWindowViewModel` holds everything in it. The window is made anew each
/// time it opens and forgotten when it closes.
@MainActor
public final class AlertWindowSheetController: NSViewController {
    public static let preferredSheetSize = KeelMetrics.alertWindowSize
    static let sheetId = "alertwin"

    public let store: KeelStore

    public var theme: KeelTheme {
        didSet { sheetOverlayView.theme = theme }
    }

    /// The open window, or `nil` while it is closed.
    public private(set) var viewModel: AlertWindowViewModel?

    let bodyView: AlertWindowBodyView
    let menus: AlertsMenuPresenter
    private let sheetOverlayView: KeelSheetOverlayView
    private var openSheet: SheetOverlay?
    private var historyTask: Task<Void, Never>?
    private var isSaving = false
    private var observerToken: UUID?
    private var keyboardLoan = AlertsKeyboardLoan()

    public init(store: KeelStore, theme: KeelTheme = .default, menus: AlertsMenuPresenter? = nil) {
        self.store = store
        self.theme = theme
        self.menus = menus ?? AlertsMenuPresenter(store: store)
        let body = AlertWindowBodyView(theme: theme.onChoiceSurface)
        self.bodyView = body
        self.sheetOverlayView = KeelSheetOverlayView(
            sheetTitle: nil,
            cardSize: Self.preferredSheetSize,
            contentView: body,
            theme: theme
        )
        super.init(nibName: nil, bundle: nil)

        body.keyboard = self.menus.keyboard
        sheetOverlayView.onCancel = { [weak self] in self?.cancel() }
        connectBody()
        observerToken = store.addObserver(isVisible: { [weak self, weak store] in
            guard let store else { return false }
            let open = !store.isLocked && store.overlays.sheet?.id == AlertWindowSheetController.sheetId
            return open || (self?.openSheet != nil)
        }) { [weak self] in
            self?.syncFromStore()
        }
        syncFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func loadView() {
        view = sheetOverlayView
    }

    /// Stops listening to the store.
    public func stop() {
        observerToken.map(store.removeObserver)
        observerToken = nil
        historyTask?.cancel()
        historyTask = nil
    }

    // MARK: Opening

    /// What the window is about. The commands of the app name it in different ways: a symbol, the `Contract.id` of an option,
    /// `pos:` or `opt:` with the id of a position (Quick Look), or the forms of `AlertWindowRequest` itself.
    static func request(for argument: String?, store: KeelStore) -> AlertWindowRequest {
        guard let argument, !argument.isEmpty else {
            return .symbol(store.effectiveTradeSymbol)
        }
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        if parts.count == 2, parts[0] == "pos" {
            return .position(id: parts[1])
        }
        if parts.count == 2, parts[0] == "opt" {
            let held = store.livePositions.first { $0.id == parts[1] }
            return .option(contractId: held?.contract.id ?? parts[1])
        }
        if store.contractsById[argument]?.kind == .option {
            return .option(contractId: argument)
        }
        return AlertWindowRequest(argument: argument)
    }

    private func syncFromStore() {
        let sheet = store.overlays.sheet.flatMap { $0.id == Self.sheetId ? $0 : nil }
        if sheet != openSheet {
            openSheet = sheet
            if let sheet {
                open(Self.request(for: sheet.argument, store: store))
            } else {
                close()
            }
        } else if sheet != nil {
            refresh()
        }
    }

    private func open(_ request: AlertWindowRequest) {
        historyTask?.cancel()
        viewModel?.close()
        bodyView.forgetFields()
        guard let model = AlertWindowViewModel(request: request, store: store) else {
            viewModel = nil
            if case .symbol(let symbol) = request, store.equityOrIndexContract(forSymbol: symbol)?.kind == .index {
                bodyView.showRefusal(
                    store.phraseBook.indexNoAlerts,
                    title: store.localizer.string("alertwin.title.new"),
                    cancelTitle: store.phraseBook.dismiss,
                    closeTitle: store.localizer.string("panel.close")
                )
                takeKeyboard()
            } else {
                // The position or the alert is gone.
                store.closeSheet(Self.sheetId)
            }
            return
        }
        viewModel = model
        model.onChange = { [weak self] in self?.refresh() }
        refresh()
        takeKeyboard()
        historyTask = Task { await model.loadHistory() }
    }

    private func close() {
        historyTask?.cancel()
        historyTask = nil
        viewModel?.close()
        viewModel = nil
        keyboardLoan.end(for: bodyView, keyboard: menus.keyboard)
    }

    /// The page behind the window must not hear the keys that are meant for it.
    private func takeKeyboard() {
        keyboardLoan.begin(for: bodyView, keyboard: menus.keyboard)
        Task { @MainActor [weak self] in
            guard let self, self.openSheet != nil else { return }
            self.bodyView.reclaimKeys()
        }
    }

    /// Waits until the bars of the preview have arrived, for tests and pictures.
    func waitForHistory() async {
        await historyTask?.value
    }

    // MARK: Contents

    private func refresh() {
        guard let viewModel else { return }
        bodyView.show(viewModel, closeTitle: store.localizer.string("panel.close"))
    }

    private func connectBody() {
        bodyView.onOpenSubjectMenu = { [weak self] in self?.openSubjectMenu(under: $0) }
        bodyView.onCancel = { [weak self] in self?.cancel() }
        bodyView.onTab = { [weak self] in
            guard let form = self?.bodyView.form else { return false }
            return form.sentence.focusFirst() || form.focusNote()
        }
        bodyView.onSave = { [weak self] in
            Task { @MainActor in
                await self?.save()
            }
        }

        let form = bodyView.form
        form.grid.onChoose = { [weak self] kind in
            guard let self else { return }
            // The fields of the old kind go away: the keyboard goes back to the window first.
            self.bodyView.reclaimKeys()
            self.viewModel?.chooseKind(kind)
        }
        form.sentence.onType = { [weak self] in self?.viewModel?.typeText($0, in: $1) }
        form.sentence.onEndEditing = { [weak self] in self?.viewModel?.endEditing($0) }
        form.sentence.onStep = { [weak self] in self?.viewModel?.stepValue($0, direction: $1, tenSteps: $2) }
        form.sentence.onFocusChanged = { [weak self] in self?.viewModel?.focusedField = $0 }
        form.sentence.onOpenPicker = { [weak self] in self?.openPicker($0, under: $1) }
        form.sentence.onLeave = { [weak self] isForward in
            guard let self else { return }
            if !isForward || !self.bodyView.form.focusNote() {
                self.bodyView.reclaimKeys()
            }
        }
        form.repeatRules.onChoose = { [weak self] rule in
            self?.viewModel?.chooseRepeat(rule)
            self?.bodyView.reclaimKeys()
        }
        form.onOpenHours = { [weak self] in self?.openHoursMenu(under: $0) }
        form.onTypeNote = { [weak self] in self?.viewModel?.setNote($0) }
    }

    // MARK: Menus

    private func openSubjectMenu(under button: NSView) {
        guard let viewModel else { return }
        menus.open(viewModel.subjectMenu.map { entry in
            switch entry {
            case .separator:
                return .separator
            case .header(let title):
                return .header(title)
            case .choice(let request, let title, let isSelected):
                return .item(title: title, isChecked: isSelected) { [weak self] in
                    self?.chooseSubject(request)
                }
            }
        }, under: button)
    }

    private func chooseSubject(_ request: AlertWindowRequest) {
        guard let viewModel else { return }
        historyTask = Task { await viewModel.chooseSubject(request) }
    }

    private func openPicker(_ token: AlertPickerToken, under button: NSView) {
        menus.open(token.options.map { option in
            .item(title: option.label, isChecked: option.id == token.selectedId) { [weak self] in
                self?.viewModel?.chooseOption(option.id, for: token.id)
            }
        }, under: button)
    }

    private func openHoursMenu(under button: NSView) {
        guard let viewModel else { return }
        menus.open(viewModel.hoursOptions.map { option in
            // The menu names the hours; what a half day or the night does to them stands beside the button.
            let range = option.subtitle.split(separator: ",").first.map(String.init) ?? option.subtitle
            return .item(title: "\(option.title) \u{00B7} \(range)", isChecked: option.isSelected) { [weak self] in
                self?.viewModel?.chooseHours(option.choice)
            }
        }, under: button)
    }

    // MARK: Leaving

    /// Escape and Cancel close this window and nothing else.
    private func cancel() {
        store.closeSheet(Self.sheetId)
    }

    /// Adds or saves the alert. A number that cannot be read keeps the window open and gets the keyboard.
    func save() async {
        // A double click or a second Return while the first one is still being written must not add the alert twice.
        guard let viewModel, !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        if await !viewModel.save() {
            let unreadable = viewModel.sentence.compactMap { part -> AlertFieldKey? in
                if case .number(let token) = part, !token.isValid { return token.id }
                return nil
            }
            unreadable.first.map { _ = bodyView.form.sentence.focus($0) }
        }
    }

    // MARK: Keys

    /// Keys of the window while it is open. Returns `false` for a key that is not the window's.
    func handleKey(_ event: KeyInputEvent) async -> Bool {
        guard openSheet != nil, store.overlays.sheet?.id == Self.sheetId else { return false }
        if event.key == .escape {
            cancel()
            return true
        }
        guard let viewModel else { return false }
        switch viewModel.handleKey(event) {
        case .ignored:
            return false
        case .handled:
            break
        case .focus(let field):
            if let field {
                bodyView.form.sentence.focus(field)
            } else {
                bodyView.form.focusNote()
            }
        case .save:
            await save()
        }
        return true
    }
}

// MARK: - The Sheet's Contents

/// Head with the subject and its price, the preview on the left, the form on the right, and the buttons.
@MainActor
final class AlertWindowBodyView: AlertsSurfaceView, KeelKeyboardFirst {
    var firstForKeyboard: NSView? { self }

    static let headHeight: CGFloat = KeelPanelCloseButton.headHeight
    static let footHeight: CGFloat = 56
    private static let margin: CGFloat = 20

    var onOpenSubjectMenu: ((NSView) -> Void)?
    var onCancel: (() -> Void)?
    var onSave: (() -> Void)?
    /// Tab while the window itself has the keyboard; `false` when nothing in it takes it.
    var onTab: (() -> Bool)?

    let closeButton: KeelPanelCloseButton
    let titleLabel: AlertsTextView
    let subjectButton: KeelPullDownButton
    let nameLabel: AlertsTextView
    let lastLabel: AlertsTextView
    let changeLabel: AlertsTextView
    private let ageLabel: AlertsTextView
    let previewColumn: AlertPreviewColumnView
    let form: AlertFormView
    let footerLabel: AlertsTextView
    let cancelButton: KeelButton
    let saveButton: KeelButton
    let refusalLabel: AlertsTextView
    private let formScroll = KeelScrollView()
    private var isRefusal = false

    override init(theme: KeelTheme) {
        closeButton = KeelPanelCloseButton(spokenTitle: "", theme: theme)
        titleLabel = AlertsTextView(
            size: KeelTextStyle.title2.pointSize,
            lineHeight: KeelTextStyle.title2.lineHeight,
            weight: KeelTextStyle.title2.defaultWeight(emphasized: false),
            theme: theme
        )
        subjectButton = KeelPullDownButton(title: "", theme: theme)
        subjectButton.titleWeight = .semibold
        nameLabel = AlertsTextView(size: 13, lineHeight: 16, ink: .muted, theme: theme)
        lastLabel = AlertsTextView(size: 15, lineHeight: 20, weight: .semibold, usesFiguresFont: true, theme: theme)
        changeLabel = AlertsTextView(size: 13, lineHeight: 16, usesFiguresFont: true, theme: theme)
        ageLabel = AlertsTextView(size: 13, lineHeight: 16, ink: .muted, theme: theme)
        previewColumn = AlertPreviewColumnView(theme: theme)
        form = AlertFormView(theme: theme)
        footerLabel = AlertsTextView(size: 11, lineHeight: 14, ink: .muted, theme: theme)
        cancelButton = KeelButton(title: "", theme: theme)
        saveButton = KeelButton(title: "", role: .primary, theme: theme)
        refusalLabel = AlertsTextView(size: 13, lineHeight: 18, ink: .muted, wraps: true, placement: .center, theme: theme)
        super.init(theme: theme)

        formScroll.drawsBackground = false
        formScroll.hasVerticalScroller = true
        formScroll.autohidesScrollers = true
        formScroll.verticalScrollElasticity = .none
        formScroll.documentView = form

        [closeButton, titleLabel, subjectButton, nameLabel, lastLabel, changeLabel, ageLabel, previewColumn, formScroll,
         refusalLabel, footerLabel, cancelButton, saveButton].forEach(addSubview)

        closeButton.onClose = { [weak self] in self?.onCancel?() }
        subjectButton.onPress = { [weak self] _ in
            guard let self else { return }
            self.onOpenSubjectMenu?(self.subjectButton)
        }
        cancelButton.onAction = { [weak self] in self?.onCancel?() }
        saveButton.onAction = { [weak self] in self?.onSave?() }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    /// What no control used climbs to the window; `AlertWindowSheetController.handleKey` hears it there.
    override var acceptsFirstResponder: Bool { true }

    /// The window has the keyboard when it opens, and says "Tab to edit": the first Tab goes to the value, not to the first control.
    override func keyDown(with event: NSEvent) {
        let isTab = event.keyCode == 48 && event.modifierFlags.isDisjoint(with: [.shift, .command, .control, .option])
        if isTab, !isRefusal, window?.firstResponder === self, onTab?() == true { return }
        super.keyDown(with: event)
    }

    /// A click beside the controls takes the keyboard out of a field.
    override func mouseDown(with event: NSEvent) { reclaimKeys() }

    func forgetFields() {
        form.sentence.forgetFields()
    }

    func show(_ model: AlertWindowViewModel, closeTitle: String) {
        isRefusal = false
        closeButton.spokenTitle = closeTitle
        titleLabel.text = model.title
        subjectButton.title = model.subjectTitle
        subjectButton.toolTip = model.subjectTooltip
        subjectButton.setAccessibilityLabel(model.subjectTitle)
        subjectButton.setAccessibilityHelp(model.subjectTooltip)
        nameLabel.text = model.subjectDetail
        nameLabel.toolTip = model.subjectDetail
        lastLabel.text = model.lastPriceText ?? ""
        changeLabel.text = model.changeText ?? ""
        ageLabel.text = model.priceAgeText ?? ""
        changeLabel.ink = model.changeTone == .neutral ? .muted : model.changeTone == .positive ? .rise : .fall
        footerLabel.text = model.footer
        cancelButton.title = model.cancelTitle
        cancelButton.customToolTip = model.cancelTooltip
        saveButton.title = model.saveTitle
        saveButton.customToolTip = model.saveTooltip
        saveButton.isEnabled = model.canSave
        setAccessibilityLabel(model.title)
        let hasNewPreview = previewColumn.show(model)
        let hasNewForm = form.show(model)
        showParts(hasNewParts: hasNewPreview || hasNewForm)
    }

    /// An index has no alerts: the window says so and can only be closed.
    func showRefusal(_ text: String, title: String, cancelTitle: String, closeTitle: String) {
        isRefusal = true
        closeButton.spokenTitle = closeTitle
        titleLabel.text = title
        refusalLabel.text = text
        cancelButton.title = cancelTitle
        cancelButton.customToolTip = nil
        setAccessibilityLabel(title)
        showParts(hasNewParts: true)
    }

    private func showParts(hasNewParts: Bool) {
        [subjectButton, nameLabel, lastLabel, changeLabel, ageLabel, previewColumn, formScroll, footerLabel, saveButton].forEach {
            $0.isHidden = isRefusal
        }
        refusalLabel.isHidden = !isRefusal
        let words = [titleLabel, nameLabel, lastLabel, changeLabel, ageLabel, footerLabel].map(\.text)
        layoutIfChanged([isRefusal, words, subjectButton.title, cancelButton.title, saveButton.title])
        if hasNewParts {
            needsLayout = true
        }
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        layoutHead()

        let bodyHeight = max(0, bounds.height - Self.headHeight - Self.footHeight)
        let previewWidth = min(AlertPreviewColumnView.width, bounds.width * 0.5)
        place(previewColumn, x: 0, y: Self.headHeight, width: previewWidth, height: bodyHeight)
        place(formScroll, x: previewWidth, y: Self.headHeight, width: bounds.width - previewWidth, height: bodyHeight)
        let formHeight = form.height(forWidth: formScroll.contentSize.width)
        form.frame = CGRect(x: 0, y: 0, width: formScroll.contentSize.width, height: max(formHeight, bodyHeight))
        place(refusalLabel, x: 60, y: bounds.midY - 18, width: bounds.width - 120, height: 36)

        let footMiddle = bounds.height - Self.footHeight * 0.5
        let saveWidth = max(104, saveButton.intrinsicContentSize.width)
        var x = bounds.width - Self.margin
        if !isRefusal {
            x -= saveWidth
            place(saveButton, x: x, midY: footMiddle, width: saveWidth)
            x -= 8
        }
        x -= cancelButton.intrinsicContentSize.width
        place(cancelButton, x: x, midY: footMiddle)
        place(footerLabel, x: Self.margin, y: footMiddle - 7, width: x - Self.margin - 8, height: 14)
    }

    private func layoutHead() {
        let middle = Self.headHeight * 0.5
        closeButton.placeInHead()
        var x = KeelPanelCloseButton.edgeInset + KeelPanelCloseButton.discSize + 10
        x = place(titleLabel, x: x, midY: middle) + 10
        guard !isRefusal else { return }
        x = place(subjectButton, x: x, midY: middle) + 10

        let quoteWidth = lastLabel.text.isEmpty ? 0 : 12 + lastLabel.fittingWidth + (changeLabel.text.isEmpty ? 0 : 8 + changeLabel.fittingWidth)
            + (ageLabel.text.isEmpty ? 0 : 8 + ageLabel.fittingWidth)
        let room = bounds.width - Self.margin - x - (quoteWidth == 0 ? 0 : quoteWidth + 10)
        let showNameWidth = room >= nameLabel.fittingWidth ? nameLabel.fittingWidth : max(0, room)
        x = place(nameLabel, x: x, midY: middle, width: showNameWidth)
        quoteEdge = quoteWidth == 0 ? nil : x + 10
        guard quoteWidth > 0 else { return }
        x = place(lastLabel, x: x + 22, midY: middle) + 8
        // Both numbers stand on one line of writing.
        x = place(changeLabel, x: x, midY: middle + 1)
        if !ageLabel.text.isEmpty { place(ageLabel, x: changeLabel.text.isEmpty ? x : x + 8, midY: middle + 1) }
    }

    /// Leading edge of the price, where its hairline runs.
    private var quoteEdge: CGFloat?

    override func draw(_ dirtyRect: NSRect) {
        let color = theme.separator
        hairline(
            from: CGPoint(x: 0, y: Self.headHeight - 0.25),
            to: CGPoint(x: bounds.width, y: Self.headHeight - 0.25),
            color: color,
            width: 0.5
        )
        let footTop = bounds.height - Self.footHeight
        hairline(from: CGPoint(x: 0, y: footTop + 0.25), to: CGPoint(x: bounds.width, y: footTop + 0.25), color: color, width: 0.5)
        guard !isRefusal, let quoteEdge else { return }
        let edge = quoteEdge
        hairline(from: CGPoint(x: edge, y: 16), to: CGPoint(x: edge, y: Self.headHeight - 16), color: color, width: 0.5)
    }
}

// MARK: - Preview Column

/// The left half: how often the alert would have sounded, on a chart of the last five trading days.
@MainActor
final class AlertPreviewColumnView: AlertsSurfaceView {
    static let width: CGFloat = 500
    private static let margin: CGFloat = 12
    private static let topPadding: CGFloat = 10
    private static let captionHeight: CGFloat = 16

    let captionLabel: AlertsTextView
    let countLabel: AlertsTextView
    let rangeLabel: AlertsTextView
    let chart: AlertPreviewChartView
    let placeholderLabel: AlertsTextView
    let soundedLabel: AlertsTextView
    let legend: AlertPreviewLegendView
    private var hasCount = false

    override init(theme: KeelTheme) {
        captionLabel = AlertsTextView(size: 13, lineHeight: 16, weight: .bold, theme: theme)
        countLabel = AlertsTextView(size: 13, lineHeight: 16, weight: .semibold, ink: .warning, theme: theme)
        rangeLabel = AlertsTextView(size: 11, lineHeight: 16, ink: .muted, theme: theme)
        chart = AlertPreviewChartView(theme: theme)
        placeholderLabel = AlertsTextView(size: 13, lineHeight: 18, ink: .muted, wraps: true, placement: .center, theme: theme)
        soundedLabel = AlertsTextView(size: 12, lineHeight: 16, wraps: true, theme: theme)
        legend = AlertPreviewLegendView(theme: theme)
        super.init(theme: theme)
        [captionLabel, countLabel, rangeLabel, chart, placeholderLabel, soundedLabel, legend].forEach(addSubview)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @discardableResult
    func show(_ model: AlertWindowViewModel) -> Bool {
        let preview = model.preview
        let series = preview.placeholder == nil ? model.previewSeries : nil
        hasCount = model.repeatButtons.contains { $0.countText != nil }
        captionLabel.text = preview.caption
        countLabel.text = preview.countText
        rangeLabel.text = preview.dateRangeText
        placeholderLabel.text = preview.placeholder ?? ""
        soundedLabel.text = preview.soundedText
        soundedLabel.ink = hasCount ? .text : .muted
        legend.soundsText = preview.soundsLegend
        legend.quietText = preview.quietLegend
        legend.barsText = preview.barsCaption
        legend.isHidden = !hasCount || series == nil
        chart.isHidden = series == nil
        if let series {
            chart.dateLocaleIdentifier = model.store.localizer.language.localeIdentifier
            chart.shownClock = model.store.localizer.clock
            chart.show(
                series,
                isRising: model.isRising,
                isHollowRising: model.store.settings.candleStyle == .hollowRising,
                summary: "\(preview.countText). \(preview.soundedText)",
                levelTooltip: model.store.localizer.string("alertwin.level"),
                lastPriceTooltip: model.store.localizer.string("alertwin.last")
            )
        }
        setAccessibilityLabel(preview.caption)
        return layoutIfChanged([preview, hasCount, series?.pane != nil])
    }

    override func layout() {
        super.layout()
        var x = Self.margin
        let top = Self.topPadding
        var headerBottom = top + Self.captionHeight
        let maxRight = bounds.width - Self.margin
        for (index, label) in [captionLabel, countLabel, rangeLabel].enumerated() {
            let needed = label.fittingWidth
            guard needed > 0 else {
                place(label, x: x, y: top, width: 0, height: 16)
                continue
            }
            if index == 2, x > Self.margin, x + needed > maxRight {
                // Range label wraps cleanly onto a second line in narrow widths or long locales instead of truncating.
                place(label, x: Self.margin, y: top + Self.captionHeight + 2, width: min(needed, max(0, maxRight - Self.margin)), height: 16)
                headerBottom = top + Self.captionHeight * 2 + 2
            } else {
                let width = min(needed, max(0, maxRight - x))
                place(label, x: x, y: top, width: width, height: 16)
                x += width + 8
            }
        }

        let inner = bounds.width - Self.margin * 2
        let soundedHeight = soundedLabel.height(forWidth: inner)
        let legendHeight = legend.height(forWidth: inner)
        let textHeight = (soundedHeight > 0 ? 8 + soundedHeight : 0) + (legend.isHidden ? 0 : 4 + legendHeight)
        let chartTop = headerBottom + 6
        var bottom = chartTop
        if chart.isHidden {
            // The words stand in the middle of the empty column.
            let room = max(0, bounds.height - chartTop - textHeight - 8)
            let height = min(placeholderLabel.height(forWidth: inner - 60), room)
            place(placeholderLabel, x: Self.margin + 30, y: chartTop + ((room - height) * 0.5).rounded(), width: inner - 60, height: height)
            bottom += room
        } else {
            let wished = AlertPreviewChartView.height(hasPane: chart.series?.pane != nil)
            let height = max(120, min(wished, bounds.height - chartTop - textHeight - 8))
            // Leave 2 pt trailing clearance so the bell level pill's 1 pt outer stroke never touches the column separator (`A154`).
            let chartWidth = min(AlertPreviewChartView.width, bounds.width - Self.margin - 2)
            place(chart, x: Self.margin, y: chartTop, width: chartWidth, height: height)
            bottom += height
        }
        if soundedHeight > 0 {
            place(soundedLabel, x: Self.margin, y: bottom + 8, width: inner, height: soundedHeight)
            bottom += 8 + soundedHeight
        }
        place(legend, x: Self.margin, y: bottom + 4, width: inner, height: legendHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        let edge = bounds.width - 0.25
        hairline(from: CGPoint(x: edge, y: 0), to: CGPoint(x: edge, y: bounds.height), color: theme.separator, width: 0.5)
    }
}

// MARK: - Form

/// The right half: the kinds, the sentence with its numbers, Repeat, Hours and the note.
@MainActor
final class AlertFormView: AlertsSurfaceView {
    private static let margin: CGFloat = 16
    private static let labelWidth = AlertKindGridView.labelWidth
    private static let fieldEdge = AlertKindGridView.labelWidth + AlertKindGridView.labelGap
    private static let rowGap: CGFloat = 8

    var onOpenHours: ((NSView) -> Void)?
    var onTypeNote: ((String) -> Void)?

    let questionLabel: AlertsTextView
    let keyHintLabel: AlertsTextView
    let grid: AlertKindGridView
    let sentence: AlertSentenceRowView
    let repeatRules: AlertRepeatRulesView
    let repeatHintLabel: AlertsTextView
    let hoursButton: KeelPullDownButton
    let hoursLabel: AlertsTextView
    let noteField: KeelTextField
    private let repeatCaption: AlertsTextView
    private let hoursCaption: AlertsTextView
    private let noteCaption: AlertsTextView

    override init(theme: KeelTheme) {
        func caption() -> AlertsTextView {
            AlertsTextView(size: 11, lineHeight: 14, weight: .semibold, ink: .muted, theme: theme)
        }
        questionLabel = AlertsTextView(size: 13, lineHeight: 16, weight: .bold, theme: theme)
        keyHintLabel = AlertsTextView(size: 11, lineHeight: 16, ink: .muted, placement: .trailing, theme: theme)
        grid = AlertKindGridView(theme: theme)
        sentence = AlertSentenceRowView(theme: theme)
        repeatRules = AlertRepeatRulesView(theme: theme)
        repeatHintLabel = AlertsTextView(size: 11, lineHeight: 14, ink: .muted, wraps: true, theme: theme)
        hoursButton = KeelPullDownButton(title: "", theme: theme)
        hoursLabel = AlertsTextView(size: 11, lineHeight: 16, ink: .muted, wraps: true, theme: theme)
        noteField = KeelTextField(theme: theme)
        repeatCaption = caption()
        hoursCaption = caption()
        noteCaption = caption()
        super.init(theme: theme)
        [questionLabel, keyHintLabel, grid, sentence, repeatCaption, repeatRules, repeatHintLabel,
         hoursCaption, hoursButton, hoursLabel, noteCaption, noteField].forEach(addSubview)
        hoursButton.onPress = { [weak self] _ in
            guard let self else { return }
            self.onOpenHours?(self.hoursButton)
        }
        noteField.onTextChanged = { [weak self] in self?.onTypeNote?($0) }
    }

    @discardableResult
    func focusNote() -> Bool {
        guard let input = noteField.subviews.first(where: { $0 is NSTextField }) else { return false }
        return giveKeys(to: input)
    }

    @discardableResult
    func show(_ model: AlertWindowViewModel) -> Bool {
        // An indicator is computed from its bars for these words: once is enough.
        let nowText = model.nowText
        let invalidText = model.problemText
        questionLabel.text = model.questionTitle
        keyHintLabel.text = model.keyHint
        grid.setAccessibilityLabel(model.questionTitle)
        grid.show(model.kindRows)
        sentence.show(
            model.sentence, id: model.sentenceId, nowText: nowText, invalidText: invalidText, spokenText: model.sentenceText
        )
        repeatCaption.text = model.repeatCaption
        repeatRules.show(model.repeatButtons, caption: model.repeatCaption)
        repeatHintLabel.text = model.repeatHint
        hoursCaption.text = model.hoursCaption
        hoursButton.title = model.hoursTitle
        hoursButton.setAccessibilityLabel("\(model.hoursCaption): \(model.hoursTitle)")
        hoursButton.isHidden = !model.canChooseHours
        hoursLabel.text = model.hoursDetail
        // Without the button beside it the sentence is the setting itself.
        hoursLabel.size = model.canChooseHours ? 11 : 13
        hoursLabel.toolTip = model.hoursDetail
        noteCaption.text = model.noteCaption
        noteField.placeholder = model.notePlaceholder
        noteField.textAlignment = .left
        noteField.setAccessibilityLabel(model.noteCaption)
        noteField.text = model.note
        return layoutIfChanged([
            model.kindRows, model.sentence, nowText, invalidText, model.questionTitle, model.keyHint, model.repeatHint,
            model.hoursTitle, model.hoursDetail, model.canChooseHours
        ])
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width) { _, _ in }
    }

    override func layout() {
        super.layout()
        _ = arrange(width: bounds.width) { view, frame in
            view.frame = frame
        }
    }

    private func arrange(width: CGFloat, place: (NSView, CGRect) -> Void) -> CGFloat {
        let left = Self.margin
        let inner = max(0, width - Self.margin * 2)
        let fields = CGRect(x: left + Self.fieldEdge, y: 0, width: max(0, inner - Self.fieldEdge), height: 0)
        var top: CGFloat = 10

        let questionWidth = questionLabel.fittingWidth
        let keyHintWidth = keyHintLabel.fittingWidth
        place(questionLabel, CGRect(x: left, y: top, width: min(questionWidth, inner), height: 16))
        if questionWidth + 8 + keyHintWidth <= inner {
            place(keyHintLabel, CGRect(x: left + questionWidth + 8, y: top, width: max(0, inner - questionWidth - 8), height: 16))
            top += 20
        } else {
            place(keyHintLabel, CGRect(x: left, y: top + 18, width: inner, height: 16))
            top += 36
        }

        let gridHeight = grid.height(forWidth: inner)
        place(grid, CGRect(x: left, y: top, width: inner, height: gridHeight))
        top += gridHeight

        let sentenceHeight = sentence.height(forWidth: inner)
        place(sentence, CGRect(x: left, y: top, width: inner, height: sentenceHeight))
        top += sentenceHeight + Self.rowGap

        func caption(_ view: NSView, height: CGFloat) {
            place(view, CGRect(x: left, y: top + ((height - 14) * 0.5).rounded(), width: Self.labelWidth, height: 14))
        }
        caption(repeatCaption, height: AlertRepeatRulesView.height)
        place(repeatRules, CGRect(x: fields.minX, y: top, width: fields.width, height: AlertRepeatRulesView.height))
        top += AlertRepeatRulesView.height + 4
        let hintHeight = repeatHintLabel.height(forWidth: fields.width)
        place(repeatHintLabel, CGRect(x: fields.minX, y: top, width: fields.width, height: hintHeight))
        top += hintHeight + Self.rowGap

        let rowHeight: CGFloat = KeelMetrics.controlHeightMedium
        caption(hoursCaption, height: rowHeight)
        var x = fields.minX
        if !hoursButton.isHidden {
            let size = hoursButton.intrinsicContentSize
            place(hoursButton, CGRect(x: x, y: top + ((rowHeight - size.height) * 0.5).rounded(), width: size.width, height: size.height))
            x += size.width + 8
        }
        let hoursAvail = max(0, fields.maxX - x)
        let hoursTextHeight = max(16, hoursLabel.height(forWidth: hoursAvail))
        let hoursRowHeight = max(rowHeight, hoursTextHeight)
        let hoursTextY = hoursTextHeight <= rowHeight ? top + ((rowHeight - hoursTextHeight) * 0.5).rounded() : top
        place(hoursLabel, CGRect(x: x, y: hoursTextY, width: hoursAvail, height: hoursTextHeight))
        top += hoursRowHeight + Self.rowGap

        caption(noteCaption, height: rowHeight)
        place(noteField, CGRect(x: fields.minX, y: top, width: fields.width, height: rowHeight))
        return top + rowHeight + 10
    }
}
