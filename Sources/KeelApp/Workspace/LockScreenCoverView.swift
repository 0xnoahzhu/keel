import AppKit
import KeelCore
import KeelDomain
import KeelStorage
import KeelUI

/// Opaque `Q-L6-Stock` Lock Screen cover (`⌘L`, toolbar Lock button, idle auto-lock, launch PIN lock;
/// `PLAN.md` A09, `ANSWERS.md` Q3, `LOCK-SPEC.md` §1–7, `r13/LOCK-SYMBOLS.md`, `lock.css` / `lock.html` / `lock.js`).
///
/// Guarantees:
/// - Completely opaque `theme.background` cover revealing zero status, account, balance, P&L, or blurred workspace data.
/// - Starts `LockScreenViewModel.start()` at initialization (launch) so idle-timeout auto-lock and live 15m candle bar
///   streaming run continuously (`ANSWERS.md`, `T19.md`).
/// - Keeps the stock picker usable even during a 5-attempt PIN lockout (`LOCK-SYMBOLS.md` §2).
/// - Exposes only safe lock elements to VoiceOver while `MainWindowController` hides the underlying workspace accessibility tree.
@MainActor
public final class LockScreenCoverView: KeelGroundView, KeelThemeable {
    public let store: KeelStore
    public let viewModel: LockScreenViewModel
    public let chartView: LockCandleChartView

    public var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            resolvedTheme = theme
            chartView.theme = theme
            pickerButton.theme = theme
            touchIDButton.theme = theme
            unlockGroundView.theme = theme
            forgotPinButton.theme = theme
            pickerDropdownView?.theme = theme
            resetDialog?.theme = theme
            syncLabels()
            needsLayout = true
            needsDisplay = true
        }
    }

    public private(set) var resetDialog: ResetKeelDialog?

    /// Counts how many times `noteUserActivity()` was forwarded by workspace events (used by A09 tests per `ANSWERS.md`).
    public private(set) var recordedActivityCount: Int = 0
    /// Counts how many times `reloadFromViewModel()` ran (used by A173 minimized/locked quote-cost checks).
    public private(set) var reloadCount: Int = 0
    /// True once `viewModel.start()` was invoked at launch (`ANSWERS.md`).
    public private(set) var isStarted: Bool = false
    /// Invoked once when the one-shot minimized lock candle snapshot finishes loading so the host can flush the backing store (`A173`).
    var onHiddenLockSnapshotReady: (@MainActor () -> Void)?

    private var resolvedTheme: KeelTheme
    public let pickerButton: LockStockPickerButton
    public let touchIDButton: LockTouchIDButton
    public let forgotPinButton: LockForgotPinButton

    /// What the padlock in the corner does, in words, to the left of it, and the ground that both stand on.
    let unlockWordsView = LockLabelView()
    let unlockGroundView: LockUnlockGroundView
    private let titleView = LockLabelView()
    private let dateView = LockLabelView()
    let messageView = LockLabelView()
    let pinCellsView = LockPinCellsView()
    private var announcedMessage = ""
    private var wasShaking = false

    private var pickerDismissBackdrop: PickerDismissBackdropView?
    private var pickerDropdownView: LockPickerDropdownView?
    private var observerToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        self.resolvedTheme = activeTheme

        let vm = LockScreenViewModel(store: store)
        self.viewModel = vm
        self.chartView = LockCandleChartView(theme: activeTheme)
        self.pickerButton = LockStockPickerButton(theme: activeTheme)
        self.touchIDButton = LockTouchIDButton(theme: activeTheme)
        self.forgotPinButton = LockForgotPinButton(theme: activeTheme)
        self.unlockGroundView = LockUnlockGroundView(button: touchIDButton, theme: activeTheme)

        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        let clock = store.clock
        chartView.chartModelProvider = { [weak vm] w, h in
            vm?.chart(width: w, height: h)
                ?? LockChart(bars: [], lastPrice: nil, now: clock.now, width: w, height: h)
        }
        chartView.currentDateProvider = { clock.now }
        chartView.noteProvider = { [weak vm] in vm?.chartNote }

        pickerButton.onPress = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.togglePicker()
            }
        }
        touchIDButton.onPress = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.unlockWithTouchID()
            }
        }
        forgotPinButton.onPress = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.openReset()
            }
        }

        addSubview(unlockGroundView)
        addSubview(unlockWordsView)
        addSubview(titleView)
        addSubview(dateView)
        addSubview(chartView)
        addSubview(pickerButton)
        addSubview(pinCellsView)
        addSubview(messageView)
        addSubview(touchIDButton)
        addSubview(forgotPinButton)

        vm.onChange = { [weak self] in
            self?.reloadFromViewModel()
        }
        vm.onHiddenSnapshotReady = { [weak self] in
            guard let self else { return }
            self.reloadFromViewModel()
            self.onHiddenLockSnapshotReady?()
        }
        observerToken = store.addObserver(isVisible: { [weak store] in store?.isLocked == true }) { [weak self] in
            self?.reloadFromViewModel()
        }

        // Start `LockScreenViewModel` at launch, not when a page opens (`ANSWERS.md`, `T19.md`).
        vm.start()
        isStarted = true
        reloadFromViewModel()
        // Nobody under the cover keeps the keyboard. The window itself hears the PIN and sends it here.
        takesKeyboard(first: { [weak self] in self?.window?.contentView })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    /// Stops the lock screen's background 1-second clock & live-bar subscription task on shutdown.
    public func stop() async {
        await viewModel.stop()
        isStarted = false
    }

    /// Resets the idle auto-lock timer whenever any key press, click, or scroll occurs in any Keel window (`ANSWERS.md`).
    public func noteUserActivity() {
        guard !store.isLocked else { return }
        recordedActivityCount += 1
        Task { @MainActor in
            await viewModel.noteActivity()
        }
    }

    /// Synchronous async variant for deterministic unit testing on `TestClock`.
    public func noteUserActivityNow() async {
        guard !store.isLocked else { return }
        recordedActivityCount += 1
        await viewModel.noteActivity()
    }

    /// Ensures the lock screen's 15-minute bar series is loaded immediately (e.g. after locking in a snapshot case).
    public func refreshLockStateAndCandles() async {
        await viewModel.tick()
        await store.market.settled()
        await viewModel.tick()
        reloadFromViewModel()
    }

    /// Every press of a key while Keel is locked, one after the other. Touch ID waits for a finger, and a PIN can be typed
    /// meanwhile: it does not hold up the presses that follow.
    func takeKey(_ event: KeyInputEvent) {
        if isPressOfTouchID(event) {
            Task { @MainActor in await handleKeyInput(event) }
        } else {
            store.keyAnswers.answer { await self.handleKeyInput(event) }
        }
    }

    private func isPressOfTouchID(_ event: KeyInputEvent) -> Bool {
        (event.key == .return || event.key == .space)
            && viewModel.isFocused(.touchID)
            && viewModel.resetForm == nil
            && event.modifiers.isDisjoint(with: [.command, .control, .option])
    }

    /// Forwards a `KeyInputEvent` through `LockScreenViewModel` / `KeelStore` and returns the dispatch outcome.
    @discardableResult
    public func handleKeyInput(_ event: KeyInputEvent) async -> KeyDispatchOutcome {
        if isPressOfTouchID(event) {
            await viewModel.unlockWithTouchID()
            reloadFromViewModel()
            return .handledByLock(store.isLocked ? .swallowed : .unlocked)
        }
        let outcome = await store.handleKeyEvent(event)
        await viewModel.tick()
        reloadFromViewModel()
        return outcome
    }

    public func reloadFromViewModel() {
        reloadCount += 1
        if store.isLocked {
            store.viewModelBuildCount &+= 1
        }
        setAccessibilityLabel(viewModel.title)
        chartView.hollowCandles = (store.settings.candleStyle == .hollowRising)

        pickerButton.symbol = viewModel.symbol
        pickerButton.companyName = viewModel.symbolName
        pickerButton.accessibilityTitle = viewModel.pickerLabel
        pickerButton.isMenuOpen = viewModel.isPickerOpen
        pickerButton.showsFocusRing = viewModel.isFocused(.stockPicker)

        touchIDButton.isHidden = !viewModel.showsTouchID
        touchIDButton.title = viewModel.touchIDTitle
        touchIDButton.isEnabled = viewModel.isTouchIDEnabled
        touchIDButton.isAsking = viewModel.isAskingForFinger
        touchIDButton.showsFocusRing = viewModel.isFocused(.touchID)

        forgotPinButton.title = viewModel.forgotTitle
        forgotPinButton.showsFocusRing = viewModel.isFocused(.forgotPIN)

        syncLabels()
        announceMessage()
        shakeAfterWrongPin()
        syncPickerDropdown()
        syncResetDialog()

        chartView.needsDisplay = true
        needsLayout = true
        needsDisplay = true
    }

    private func syncPickerDropdown() {
        guard viewModel.isPickerOpen, !viewModel.pickerItems.isEmpty else {
            pickerDropdownView?.removeFromSuperview()
            pickerDismissBackdrop?.removeFromSuperview()
            pickerDropdownView = nil
            pickerDismissBackdrop = nil
            return
        }

        if let dropdown = pickerDropdownView, let backdrop = pickerDismissBackdrop {
            dropdown.items = viewModel.pickerItems
            backdrop.frame = bounds
            layoutPickerDropdown(dropdown)
            return
        }

        let backdrop = PickerDismissBackdropView { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                await self.viewModel.closePicker()
            }
        }
        backdrop.frame = bounds
        addSubview(backdrop)
        pickerDismissBackdrop = backdrop

        let dropdown = LockPickerDropdownView(
            items: viewModel.pickerItems,
            theme: resolvedTheme,
            onHoverIndex: { [weak self] idx in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.pointAtPickerItem(idx)
                }
            },
            onSelectSymbol: { [weak self] sym in
                guard let self else { return }
                Task { @MainActor in
                    await self.viewModel.chooseStock(sym)
                }
            }
        )
        addSubview(dropdown)
        pickerDropdownView = dropdown
        layoutPickerDropdown(dropdown)
    }

    private func layoutPickerDropdown(_ dropdown: LockPickerDropdownView) {
        let size = dropdown.preferredSize(maxHeight: min(576, max(160, bounds.height - 96)))
        let width = max(pickerButton.frame.width, size.width)
        dropdown.frame = CGRect(x: (pickerButton.frame.midX - width * 0.5).rounded(), y: pickerButton.frame.maxY + 5, width: width, height: size.height)
    }

    private func syncResetDialog() {
        guard let form = viewModel.resetForm else {
            resetDialog?.removeFromSuperview()
            resetDialog = nil
            return
        }
        if let existing = resetDialog {
            existing.form = form
            existing.theme = resolvedTheme
            existing.frame = bounds
        } else {
            let dialog = ResetKeelDialog(viewModel: viewModel, form: form, theme: resolvedTheme)
            dialog.frame = bounds
            addSubview(dialog)
            resetDialog = dialog
        }
    }

    private let bottomStripHeight: CGFloat = 180

    override public func layout() {
        super.layout()
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        // The top row answers the toolbar of the window place by place: where the search field is, the stock; where Lock is, the way
        // back in, in the same rectangle, so that the pointer that has just locked Keel stands on it (the owner, 2026-12-23).
        let unlockFrame = ToolbarBarView.lockButtonFrame(inWidth: rect.width)
        let pickerW: CGFloat = 300
        pickerButton.frame = CGRect(x: ((rect.width - pickerW) * 0.5).rounded(), y: unlockFrame.minY, width: pickerW, height: unlockFrame.height)
        // Only whole: beside a long name in a narrow window the padlock alone says it.
        let wordsW = ceil(KeelTypography.measureSingleLine(unlockWordsView.text, font: Self.unlockWordsFont).width) + 2
        let wordsX = unlockFrame.minX + 1 - wordsW
        let wordsFrame = CGRect(x: wordsX, y: unlockFrame.midY - 9, width: wordsW, height: 18)
        let groundX = wordsX + 2 - 16 // 16 before the first letter; the view of the words begins 2 before it
        let groundFrame = CGRect(x: groundX, y: unlockFrame.minY, width: unlockFrame.maxX - groundX, height: unlockFrame.height)
        unlockGroundView.frame = groundFrame
        let showWords = !touchIDButton.isHidden && groundFrame.minX >= pickerButton.frame.maxX + 8
        unlockWordsView.isHidden = !showWords
        unlockGroundView.isHidden = !showWords
        touchIDButton.hasOwnGround = !showWords
        if showWords {
            unlockGroundView.host(
                words: unlockWordsView,
                button: touchIDButton,
                wordsFrame: wordsFrame.offsetBy(dx: -groundFrame.minX, dy: -groundFrame.minY),
                buttonFrame: unlockFrame.offsetBy(dx: -groundFrame.minX, dy: -groundFrame.minY)
            )
        } else {
            if unlockWordsView.superview !== self { addSubview(unlockWordsView) }
            unlockWordsView.frame = wordsFrame
            if touchIDButton.superview !== self { addSubview(touchIDButton) }
            touchIDButton.frame = unlockFrame
        }

        let titleX = markBox.maxX + 10
        let titleW = max(0, pickerButton.frame.minX - 16 - titleX)
        titleView.frame = CGRect(x: titleX, y: 7, width: titleW, height: KeelTextStyle.title2.lineHeight)
        dateView.frame = CGRect(x: titleX, y: 29, width: titleW, height: 15)

        let chartTop: CGFloat = 68
        let stripTop = max(chartTop + 180, rect.height - bottomStripHeight)
        chartView.frame = CGRect(
            x: 14,
            y: chartTop,
            width: max(120, rect.width - 28),
            height: max(120, stripTop - chartTop - 12)
        )

        let cellsY = stripTop + 44
        let msgY = cellsY + 36 + 8
        pinCellsView.frame = CGRect(
            x: (rect.midX - LockPinCellsView.size.width * 0.5).rounded(),
            y: cellsY - LockPinCellsView.inset,
            width: LockPinCellsView.size.width,
            height: LockPinCellsView.size.height
        )
        messageView.frame = CGRect(x: 24, y: msgY, width: max(0, rect.width - 48), height: 18)
        let fSize = forgotPinButton.intrinsicContentSize
        forgotPinButton.frame = CGRect(
            x: ((rect.width - fSize.width) * 0.5).rounded(),
            y: msgY + 18 + 8,
            width: fSize.width,
            height: fSize.height
        )

        pickerDismissBackdrop?.frame = rect
        if let dropdown = pickerDropdownView {
            layoutPickerDropdown(dropdown)
        }
        resetDialog?.frame = rect
    }

    // MARK: - Event Isolation (`LOCK-SPEC.md` §6)

    override public func mouseDown(with event: NSEvent) {
        // Nothing under the cover hears a click.
    }

    /// Clicks made before this moment (uptime of the Mac) do not unlock: they belong to the click that locked Keel (A60).
    var refusesUnlockClicksBefore: TimeInterval {
        get { touchIDButton.refusesClicksBefore }
        set { touchIDButton.refusesClicksBefore = newValue }
    }

    override public func rightMouseDown(with event: NSEvent) {
        // Swallows context clicks while locked.
    }

    override public func otherMouseDown(with event: NSEvent) {
        // Swallows auxiliary mouse buttons while locked.
    }

    override public func scrollWheel(with event: NSEvent) {
        // Swallows scroll events from reaching the underlying workspace while locked.
    }

    override public func keyDown(with event: NSEvent) {
        guard let keyInput = MainWindowController.convertKeyEvent(event, in: window) else { return }
        takeKey(keyInput)
    }

    // MARK: - Drawing

    /// Complete opaque Graphite cover (`--bg`).
    override public var ground: NSColor { resolvedTheme.background }

    /// The line of the bottom strip, above the PIN cells and the message.
    override public var lines: [KeelGroundLine] {
        let chartTop: CGFloat = 68
        let stripTop = max(chartTop + 180, bounds.height - bottomStripHeight)
        return [KeelGroundLine(CGRect(x: 14, y: stripTop, width: max(0, bounds.width - 28), height: 1), resolvedTheme.line)]
    }

    private var isWithoutWindow: Bool { window == nil || OffscreenRenderer.isRenderingOffscreen }

    override public var paintedParts: [CGRect] {
        [markBox.insetBy(dx: -2, dy: -2)] + (touchIDButton.isHidden ? [touchIDButton.frame] : []) + (isWithoutWindow ? [WindowHeadChrome.threeButtonsFrame] : [])
    }

    override public func paint(_ dirtyRect: CGRect) {
        // 1. Top-left offscreen window controls (`19, 19`) when rendering headlessly
        if isWithoutWindow {
            WindowHeadChrome.drawTrafficLights(at: WindowHeadChrome.closeButtonOrigin, theme: resolvedTheme)
        }

        // 2. Top header Keel candlestick mark (`26 × 26`) beside the title and the date
        drawKeelCandlestickMark(in: markBox)
        if touchIDButton.isHidden {
            // Without Touch ID the PIN is typed: the shut padlock is a sign and no button.
            KeelDrawing.drawSymbol(
                named: "lock", in: touchIDButton.frame.insetBy(dx: 7, dy: 7), pointSize: 14.5, color: resolvedTheme.glassSecondaryInk
            )
        }
    }

    private var markBox: CGRect {
        CGRect(x: 96, y: 13, width: 26, height: 26)
    }

    /// The texts and the PIN cells, in the theme and the text size of now.
    private func syncLabels() {
        titleView.show(
            viewModel.title,
            font: KeelTypography.font(.title2, tabularDigits: false),
            color: resolvedTheme.text,
            alignment: .left
        )
        dateView.show(
            viewModel.dateText,
            font: KeelTypography.font(.subheadline, tabularDigits: false),
            color: resolvedTheme.muted,
            alignment: .left
        )
        unlockWordsView.show(
            viewModel.touchIDTitle,
            font: Self.unlockWordsFont,
            color: viewModel.isTouchIDEnabled ? resolvedTheme.text : resolvedTheme.muted,
            alignment: .right
        )
        // VoiceOver hears it once, from the button.
        unlockWordsView.setAccessibilityElement(false)
        let message = viewModel.message
        pinCellsView.show(
            viewModel.cells,
            isInert: viewModel.areCellsInert,
            showsCursor: !viewModel.areCellsInert && !viewModel.isPickerOpen,
            hasError: !viewModel.areCellsInert && (viewModel.isShaking || message.tone == .error),
            label: viewModel.cellsLabel,
            value: viewModel.cellsValue,
            theme: resolvedTheme
        )
        let color: NSColor
        switch message.tone {
        case .error: color = resolvedTheme.danger
        case .warning: color = resolvedTheme.warning
        case .note: color = resolvedTheme.text
        case .neutral: color = resolvedTheme.muted
        }
        messageView.show(
            message.text,
            font: KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true),
            color: color,
            alignment: .center
        )
    }

    private static var unlockWordsFont: NSFont { KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: false) }

    /// Says a new message aloud; a wait that counts down is said once, not every second.
    private func announceMessage() {
        let message = viewModel.message
        let said = message.text.filter { !$0.isNumber }
        guard said != announcedMessage else { return }
        announcedMessage = said
        guard let window, store.isLocked, message.tone != .neutral else { return }
        NSAccessibility.post(
            element: window,
            notification: .announcementRequested,
            userInfo: [.announcement: message.text, .priority: NSAccessibilityPriorityLevel.high.rawValue]
        )
    }

    private func shakeAfterWrongPin() {
        let isShaking = viewModel.isShaking
        defer { wasShaking = isShaking }
        guard isShaking, !wasShaking, window != nil, !resolvedTheme.reduceMotion else { return }
        pinCellsView.shake { [weak self] in
            guard let self, self.viewModel.isShaking else { return }
            Task { @MainActor in await self.viewModel.endShake() }
        }
    }

    /// Draws the 4-candlestick Keel mark (`lock.html` `.lk-mk` on `26 × 26` grid).
    private func drawKeelCandlestickMark(in box: CGRect) {
        KeelDrawing.fillRoundedRect(box, radius: 6, color: resolvedTheme.sunk)
        KeelDrawing.strokeRoundedRect(box.insetBy(dx: 0.25, dy: 0.25), radius: 5.75, lineWidth: 0.5, color: resolvedTheme.line)

        let ox = box.minX
        let oy = box.minY
        let neutralColor = resolvedTheme.muted
        let accentColor = resolvedTheme.accent

        let neutralRects: [CGRect] = [
            CGRect(x: ox + 4, y: oy + 14, width: 3, height: 5),
            CGRect(x: ox + 5, y: oy + 12, width: 1, height: 2),
            CGRect(x: ox + 5, y: oy + 19, width: 1, height: 2),
            CGRect(x: ox + 9, y: oy + 10, width: 3, height: 7),
            CGRect(x: ox + 10, y: oy + 8, width: 1, height: 2),
            CGRect(x: ox + 10, y: oy + 17, width: 1, height: 2),
            CGRect(x: ox + 14, y: oy + 11, width: 3, height: 5),
            CGRect(x: ox + 15, y: oy + 9, width: 1, height: 2),
            CGRect(x: ox + 15, y: oy + 16, width: 1, height: 2)
        ]
        neutralColor.setFill()
        for r in neutralRects { r.fill() }

        let accentRects: [CGRect] = [
            CGRect(x: ox + 19, y: oy + 7, width: 3, height: 8),
            CGRect(x: ox + 20, y: oy + 5, width: 1, height: 2),
            CGRect(x: ox + 20, y: oy + 15, width: 1, height: 2)
        ]
        accentColor.setFill()
        for r in accentRects { r.fill() }
    }
}

// MARK: - What Is Only Shown (Title, Date, PIN Cells, Message)

/// One line of text on the lock screen, also for VoiceOver.
@MainActor
final class LockLabelView: KeelFlippedView {
    private(set) var text = ""
    private var font = KeelTypography.font(.body)
    private var color = NSColor.clear
    private var alignment = NSTextAlignment.left

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ text: String, font: NSFont, color: NSColor, alignment: NSTextAlignment) {
        self.text = text
        self.font = font
        self.color = color
        self.alignment = alignment
        setAccessibilityElement(!text.isEmpty)
        setAccessibilityValue(text)
        needsDisplay = true
    }

    /// A click means the lock screen itself.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(text, in: bounds, font: font, color: color, alignment: alignment)
    }
}

/// The six places of the PIN. VoiceOver hears how many are filled, never what is in them.
@MainActor
final class LockPinCellsView: KeelFlippedView {
    static let cellSize = CGSize(width: 32, height: 36)
    static let cornerRadius: CGFloat = 11
    static let gap: CGFloat = 8
    static let count = 6
    /// Room for the ring around the first and the last place.
    static let inset: CGFloat = KeelFieldGlassView.focusPad
    static let size = CGSize(
        width: CGFloat(count) * cellSize.width + CGFloat(count - 1) * gap + 2 * inset,
        height: cellSize.height + 2 * inset
    )

    private var cells: [LockPinCellState] = []
    private var isInert = true
    private var showsCursor = false
    private var hasError = false
    private var theme = KeelTheme.default
    private(set) var cellGlasses: [KeelFieldGlassView] = []
    private(set) var dots: [LockPinDotView] = []

    override var mouseDownCanMoveWindow: Bool { false }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        for index in 0..<Self.count {
            let cell = Self.cellRect(index)
            let glass = KeelFieldGlassView(cornerRadius: Self.cornerRadius, isInteractive: false, isEnabled: true, theme: theme)
            glass.frame = cell
            addSubview(glass)
            cellGlasses.append(glass)

            let dot = LockPinDotView()
            dot.frame = CGRect(x: cell.midX - 4, y: cell.midY - 4, width: 8, height: 8)
            dot.isHidden = true
            addSubview(dot)
            dots.append(dot)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.textField)
        setAccessibilitySubrole(.secureTextField)
        setAccessibilityIdentifier("lock.pin")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(
        _ cells: [LockPinCellState],
        isInert: Bool,
        showsCursor: Bool,
        hasError: Bool = false,
        label: String,
        value: String,
        theme: KeelTheme
    ) {
        self.cells = cells
        self.isInert = isInert
        self.showsCursor = showsCursor
        self.hasError = hasError
        self.theme = theme
        setAccessibilityLabel(label)
        setAccessibilityEnabled(!isInert)
        if accessibilityValue() as? String != value {
            setAccessibilityValue(value)
            if window != nil { NSAccessibility.post(element: self, notification: .valueChanged) }
        }
        for idx in 0..<Self.count {
            let cellState = idx < cells.count ? cells[idx] : LockPinCellState(index: idx, isFilled: false, hasCursor: false)
            let glass = cellGlasses[idx]
            glass.theme = theme
            glass.isEnabled = !isInert
            glass.isFocused = !isInert && cellState.hasCursor && showsCursor
            glass.hasError = !isInert && hasError

            let dot = dots[idx]
            let isFilled = cellState.isFilled && !(cellState.hasCursor && showsCursor)
            dot.color = theme.glassInk
            dot.alphaValue = isInert ? 0.45 : 1
            if isFilled, dot.isHidden, window != nil, !theme.reduceMotion { dot.grow() }
            dot.isHidden = !isFilled
        }
    }

    private static func cellRect(_ index: Int) -> CGRect {
        CGRect(x: inset + CGFloat(index) * (cellSize.width + gap), y: inset, width: cellSize.width, height: cellSize.height)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func isAccessibilityFocused() -> Bool { showsCursor }

    /// Wrong PIN: the places go from side to side and come to rest where they were.
    func shake(completion: @escaping @MainActor () -> Void) {
        guard let layer else { return completion() }
        let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
        animation.values = [0, -2, 4, -7, 7, -7, 7, -7, 4, -2, 0]
        animation.duration = 0.38
        animation.timingFunctions = Array(repeating: CAMediaTimingFunction(controlPoints: 0.36, 0.07, 0.19, 0.97), count: 10)
        animation.isAdditive = true
        CATransaction.begin()
        CATransaction.setCompletionBlock { MainActor.assumeIsolated(completion) }
        layer.add(animation, forKey: Self.shakeKey)
        CATransaction.commit()
    }

    static let shakeKey = "shake"
}

/// The dot of a typed character. It grows out of its middle, a little past its size and back.
@MainActor
final class LockPinDotView: KeelFlippedView {
    static let growKey = "grow"

    var color = NSColor.clear {
        didSet { needsDisplay = true }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: bounds.height / 2, color: color)
    }

    func grow() {
        guard let layer else { return }
        let anchor = CGPoint(x: bounds.width * (0.5 - layer.anchorPoint.x), y: bounds.height * (0.5 - layer.anchorPoint.y))
        let small = CATransform3DTranslate(
            CATransform3DScale(CATransform3DMakeTranslation(anchor.x, anchor.y, 0), 0.4, 0.4, 1), -anchor.x, -anchor.y, 0
        )
        let growing = CABasicAnimation(keyPath: "transform")
        growing.fromValue = NSValue(caTransform3D: small)
        growing.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        growing.duration = 0.16
        growing.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.5, 0.5, 1)
        layer.add(growing, forKey: Self.growKey)
    }
}

// MARK: - Lock Screen Controls (`Stock Picker`, `Touch ID`, `Forgot PIN?`, `Picker Menu`)

/// `300 × 36 pt` top-center stock picker glass capsule button (`NVDA  NVIDIA Corp  ⇅`, `lock.css` `.lk-pick`).
@MainActor
public final class LockStockPickerButton: KeelFlippedView, KeelThemeable {
    public var symbol: String = "NVDA" {
        didSet { needsDisplay = true }
    }

    public var companyName: String = "" {
        didSet { needsDisplay = true }
    }

    public var accessibilityTitle: String = "" {
        didSet { setAccessibilityLabel(accessibilityTitle) }
    }

    public var isMenuOpen: Bool = false {
        didSet { needsDisplay = true }
    }

    public var showsFocusRing: Bool = false {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet {
            glassBody.theme = theme
            needsDisplay = true
        }
    }

    public var onPress: (() -> Void)?

    public let glassBody: KeelGlassBody
    private let focusOverlay = LockFocusOverlayView()
    private var isHovered = false
    private var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    private static let focusPad: CGFloat = 6

    public init(theme: KeelTheme) {
        self.theme = theme
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        glassBody.onDraw = { [weak self] rect in self?.drawContent(in: rect) }
        focusOverlay.onDraw = { [weak self] rect in self?.drawFocus(in: rect) }
        addSubview(glassBody)
        addSubview(focusOverlay)
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let changed = self.isPressed || (clearHover && self.isHovered)
            self.isPressed = false
            if clearHover { self.isHovered = false }
            if changed { self.needsDisplay = true }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func accessibilityChildren() -> [Any]? { [] }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody.needsDisplay = true
            focusOverlay.needsDisplay = true
        }
    }

    override public func layout() {
        super.layout()
        glassBody.frame = bounds
        focusOverlay.frame = bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override public var mouseDownCanMoveWindow: Bool { false }

    override public func mouseDown(with event: NSEvent) {
        isPressed = true
        needsDisplay = true
        onPress?()
    }

    override public func mouseUp(with event: NSEvent) {
        if isPressed {
            isPressed = false
            needsDisplay = true
        }
    }

    override public func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    private func drawContent(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        if isMenuOpen {
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.glassSelectedPill)
        } else if !theme.isWindowInactive, isHovered || isPressed {
            let glow = (isPressed && glassBody.isPlain) ? theme.glassPress : theme.glassGlow
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: glow)
        }

        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let nameFont = KeelTypography.font(.body, tabularDigits: false)
        let symW = ceil(KeelTypography.measureSingleLine(symbol, font: symFont).width)

        let symRect = CGRect(x: 16, y: 0, width: symW, height: rect.height)
        KeelTypography.drawSingleLine(symbol, in: symRect, font: symFont, color: theme.glassInk, alignment: .left)
        let chevRect = CGRect(x: rect.maxX - 22, y: rect.midY - 6, width: 10, height: 12)
        KeelDrawing.drawChevron(direction: .upDown, in: chevRect.insetBy(dx: -2.5, dy: -1.5), lineWidth: 1.35, color: theme.glassSecondaryInk)
        let nameRect = CGRect(x: symRect.maxX + 7, y: 0, width: max(0, chevRect.minX - 6 - (symRect.maxX + 7)), height: rect.height)
        KeelTypography.drawSingleLine(companyName, in: nameRect, font: nameFont, color: theme.glassSecondaryInk, alignment: .left)
    }

    private func drawFocus(in rect: CGRect) {
        guard showsFocusRing else { return }
        let box = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard box.width > 0, box.height > 0 else { return }
        KeelDrawing.drawFocusRing(box, radius: box.height * 0.5, color: theme.focusRing)
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Content and focus ring live on `glassBody` and `focusOverlay`.
    }
}

/// The way back in: the shut padlock, exactly where the toolbar has its open one (`lock.html` `.lk-unl`, A60). Its words stand beside it.
@MainActor
public final class LockTouchIDButton: KeelFlippedView, KeelThemeable {
    public var title: String = "" {
        didSet {
            setAccessibilityLabel(title)
            toolTip = title
        }
    }

    /// Clicks made before this moment (uptime of the Mac) belong to the click that locked Keel and do nothing (A60).
    var refusesClicksBefore: TimeInterval = 0

    /// Beside its words the button stands on `LockUnlockGroundView`; alone, in a narrow window, it stands on its own glass body.
    var hasOwnGround = true {
        didSet {
            if hasOwnGround != oldValue {
                syncOwnGround()
                needsLayout = true
                needsDisplay = true
            }
        }
    }

    /// The ground shows the ring and the state of the button.
    var onLookChanged: (() -> Void)?

    /// macOS waits for the finger: the padlock breathes meanwhile.
    var isAsking = false {
        didSet { if isAsking != oldValue { padlock.breathe(isAsking && !theme.reduceMotion) } }
    }

    let padlock = LockPadlockView()
    public let glassBody: KeelGlassBody
    private let focusOverlay = LockFocusOverlayView()

    public var isEnabled: Bool = true {
        didSet {
            glassBody.isUsable = isEnabled
            glassBody.plainFill = isEnabled ? nil : theme.controlSubtleFill.faded(by: 0.6)
            if !isEnabled { isPressed = false }
            needsLayout = true
            needsDisplay = true
            onLookChanged?()
        }
    }

    public var showsFocusRing: Bool = false {
        didSet {
            needsDisplay = true
            onLookChanged?()
        }
    }

    public var theme: KeelTheme {
        didSet {
            glassBody.theme = theme
            glassBody.plainFill = isEnabled ? nil : theme.controlSubtleFill.faded(by: 0.6)
            needsLayout = true
            needsDisplay = true
            onLookChanged?()
        }
    }

    public var onPress: (() -> Void)?

    private(set) var isHovered = false
    private(set) var isPressed = false
    private var trackingAreaRef: NSTrackingArea?

    private static let focusPad: CGFloat = 6

    public init(theme: KeelTheme) {
        self.theme = theme
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        glassBody.onDraw = { [weak self] rect in self?.drawOwnHover(in: rect) }
        focusOverlay.onDraw = { [weak self] rect in self?.drawOwnFocus(in: rect) }
        addSubview(glassBody)
        addSubview(focusOverlay)
        syncOwnGround()
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let changed = self.isPressed || (clearHover && self.isHovered)
            self.isPressed = false
            if clearHover { self.isHovered = false }
            if changed {
                self.needsDisplay = true
                self.onLookChanged?()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public func accessibilityChildren() -> [Any]? { [] }

    var spokenFrameProvider: (() -> NSRect?)?

    override public func accessibilityFrame() -> NSRect {
        if let custom = spokenFrameProvider?() { return custom }
        return super.accessibilityFrame()
    }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody.needsDisplay = true
            focusOverlay.needsDisplay = true
        }
    }

    private func syncOwnGround() {
        glassBody.isHidden = !hasOwnGround
        focusOverlay.isHidden = !hasOwnGround
        if hasOwnGround { spokenFrameProvider = nil }
        let target: NSView = hasOwnGround ? glassBody.contentView : self
        if padlock.superview !== target {
            padlock.removeFromSuperview()
            target.addSubview(padlock)
        }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
        onLookChanged?()
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
        onLookChanged?()
    }

    override public var mouseDownCanMoveWindow: Bool { false }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled, event.timestamp >= refusesClicksBefore else { return }
        isPressed = true
        needsDisplay = true
        onLookChanged?()
        onPress?()
    }

    override public func mouseUp(with event: NSEvent) {
        if isPressed {
            isPressed = false
            needsDisplay = true
            onLookChanged?()
        }
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onPress?()
        return true
    }

    private func drawOwnHover(in rect: CGRect) {
        guard hasOwnGround, (isHovered || isPressed), isEnabled, !theme.isWindowInactive else { return }
        let glow = (isPressed && glassBody.isPlain) ? theme.glassPress : theme.glassGlow
        KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: glow)
    }

    private func drawOwnFocus(in rect: CGRect) {
        guard hasOwnGround, showsFocusRing, isEnabled else { return }
        let box = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard box.width > 0, box.height > 0 else { return }
        KeelDrawing.drawFocusRing(box, radius: box.height * 0.5, color: theme.focusRing)
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Glass body and focus ring live on `glassBody` and `focusOverlay`.
    }

    override public func layout() {
        super.layout()
        glassBody.frame = bounds
        focusOverlay.frame = bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad)
        padlock.frame = bounds.insetBy(dx: 7, dy: 7)
        padlock.color = isEnabled ? theme.glassInk : theme.muted.withAlphaComponent(0.45)
    }
}

/// Draws a focus ring above a lock-screen `KeelGlassBody` without clipping to the glass capsule.
@MainActor
private final class LockFocusOverlayView: KeelFlippedView {
    var onDraw: ((CGRect) -> Void)? {
        didSet { needsDisplay = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityChildren() -> [Any]? { [] }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}

/// The padlock in its button. It breathes while macOS waits for the finger (`.lk-unl.busy .lk-pad`).
@MainActor
final class LockPadlockView: KeelFlippedView {
    static let breathKey = "breath"

    var color = NSColor.clear {
        didSet { needsDisplay = true }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var wantsBreathing = false

    override func viewDidHide() {
        super.viewDidHide()
        layer?.removeAnimation(forKey: Self.breathKey)
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        if wantsBreathing { breathe(true) }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { layer?.removeAnimation(forKey: Self.breathKey) }
        super.viewWillMove(toWindow: newWindow)
    }

    func breathe(_ isBreathing: Bool) {
        wantsBreathing = isBreathing
        guard isBreathing, window != nil, !isHiddenOrHasHiddenAncestor else {
            layer?.removeAnimation(forKey: Self.breathKey)
            return
        }
        let breath = CABasicAnimation(keyPath: "opacity")
        breath.fromValue = 0.35
        breath.toValue = 1
        breath.duration = 0.7
        breath.autoreverses = true
        breath.repeatCount = .infinity
        breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer?.add(breath, forKey: Self.breathKey)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.drawSymbol(named: "lock", in: bounds, pointSize: 14.5, color: color)
    }
}

/// The glass capsule under the words `Unlock with Touch ID` and their padlock (`.lk-unl`). A click on the words is a click on the button.
@MainActor
final class LockUnlockGroundView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    var theme: KeelTheme {
        didSet {
            glassBody.theme = theme
            syncLook()
        }
    }

    let glassBody: KeelGlassBody
    private let focusOverlay = LockFocusOverlayView()
    private let button: LockTouchIDButton
    private var isHovered = false
    private var area: NSTrackingArea?

    private static let focusPad: CGFloat = 6

    init(button: LockTouchIDButton, theme: KeelTheme) {
        self.button = button
        self.theme = theme
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        // VoiceOver has the button inside `glassBody.contentView`.
        setAccessibilityElement(false)
        glassBody.onDraw = { [weak self] rect in self?.drawHover(in: rect) }
        focusOverlay.onDraw = { [weak self] rect in self?.drawFocus(in: rect) }
        addSubview(glassBody)
        addSubview(focusOverlay)
        button.onLookChanged = { [weak self] in self?.syncLook() }
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self, clearHover, self.isHovered else { return }
            self.isHovered = false
            self.glassBody.needsDisplay = true
        }
        syncLook()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func host(words: LockLabelView, button: LockTouchIDButton, wordsFrame: CGRect, buttonFrame: CGRect) {
        let holder = glassBody.contentView
        if words.superview !== holder {
            words.removeFromSuperview()
            holder.addSubview(words)
        }
        if button.superview !== holder {
            button.removeFromSuperview()
            holder.addSubview(button)
        }
        words.frame = wordsFrame
        button.frame = buttonFrame
        button.spokenFrameProvider = { [weak self] in self?.keelAccessibilityScreenFrame() }
        syncLook()
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? LockUnlockGroundView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        button
    }

    private func syncLook() {
        glassBody.isUsable = button.isEnabled
        glassBody.plainFill = button.isEnabled ? nil : theme.controlSubtleFill.faded(by: 0.6)
        glassBody.needsDisplay = true
        focusOverlay.needsDisplay = true
    }

    override func layout() {
        super.layout()
        glassBody.frame = bounds
        focusOverlay.frame = bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let area = KeelTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        self.area = area
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
        glassBody.needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        glassBody.needsDisplay = true
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { button.mouseDown(with: event) }
    override func mouseUp(with event: NSEvent) { button.mouseUp(with: event) }

    private func drawHover(in rect: CGRect) {
        let hovered = isHovered || button.isHovered
        let pressed = button.isPressed
        guard (hovered || pressed), button.isEnabled, !theme.isWindowInactive else { return }
        let glow = (pressed && glassBody.isPlain) ? theme.glassPress : theme.glassGlow
        KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: glow)
    }

    private func drawFocus(in rect: CGRect) {
        guard button.showsFocusRing, button.isEnabled else { return }
        let box = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard box.width > 0, box.height > 0 else { return }
        KeelDrawing.drawFocusRing(box, radius: box.height * 0.5, color: theme.focusRing)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Glass body and focus ring live on `glassBody` and `focusOverlay`.
    }
}

/// Quiet `Forgot PIN?` accent text button (`LOCK-SPEC.md` §5, `lock.css` `.lk-forgot`).
@MainActor
public final class LockForgotPinButton: KeelFlippedView, KeelThemeable {
    public var title: String = "" {
        didSet {
            setAccessibilityLabel(title)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var showsFocusRing: Bool = false {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onPress: (() -> Void)?

    public init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.font(.callout, tabularDigits: false)
        let w = KeelTypography.measureSingleLine(title, font: font).width
        return NSSize(width: ceil(w + 16), height: 24)
    }

    override public var mouseDownCanMoveWindow: Bool { false }

    override public func mouseDown(with event: NSEvent) {
        onPress?()
    }

    override public func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    override public func draw(_ dirtyRect: NSRect) {
        if showsFocusRing {
            KeelDrawing.drawFocusRing(bounds, radius: 5, color: theme.focusRing)
        }
        KeelTypography.drawSingleLine(
            title,
            in: bounds,
            font: KeelTypography.font(.callout, tabularDigits: false),
            color: theme.accentInk,
            alignment: .center
        )
    }
}

/// Stock picker dropdown menu displaying the 9 built-in stocks, a thin separator, and up to 20 user-added stocks (`lock.css` `.lk-menu`).
@MainActor
private final class LockPickerDropdownView: KeelFlippedView, KeelThemeable {
    var items: [LockPickerItem] {
        didSet {
            rowsView.items = items
            needsLayout = true
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet {
            rowsView.theme = theme
            needsLayout = true
        }
    }

    private let surface = KeelLayerSurfaceView(kind: .menu, theme: .default)
    private let scrollView = KeelScrollView()
    private let rowsView: LockPickerMenuRowsView

    init(
        items: [LockPickerItem],
        theme: KeelTheme,
        onHoverIndex: @escaping (Int) -> Void,
        onSelectSymbol: @escaping (String) -> Void
    ) {
        self.items = items
        self.theme = theme
        self.rowsView = LockPickerMenuRowsView(
            items: items,
            theme: theme,
            onHoverIndex: onHoverIndex,
            onSelectSymbol: onSelectSymbol
        )
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.documentView = rowsView
        addSubview(surface)
        addSubview(scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func preferredSize(maxHeight: CGFloat) -> CGSize {
        let docH = rowsView.preferredHeight
        let nameFont = KeelTypography.font(.body, tabularDigits: false)
        var widestName: CGFloat = 140
        for item in items {
            widestName = max(widestName, KeelTypography.measureSingleLine(item.name, font: nameFont).width)
        }
        let w = max(254, min(380, ceil(30 + 54 + 10 + widestName + 18)))
        return CGSize(width: w, height: min(maxHeight, docH + 10))
    }

    override func layout() {
        super.layout()
        surface.place(in: bounds, card: bounds, radius: KeelMetrics.menuCornerRadius, theme: theme)
        let inner = bounds.insetBy(dx: 0, dy: 5)
        scrollView.frame = inner
        scrollView.fitDocument { _ in rowsView.preferredHeight }
    }

    /// The rows are drawn: VoiceOver gets one element for each stock.
    override func accessibilityChildren() -> [Any]? { rowsView.spokenRows() }
}

@MainActor
private final class LockPickerMenuRowsView: KeelFlippedView, KeelThemeable {
    var items: [LockPickerItem] {
        didSet {
            guard items != oldValue else { return }
            needsDisplay = true
            spoken = nil
        }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    let onHoverIndex: (Int) -> Void
    let onSelectSymbol: (String) -> Void

    private var trackingAreaRef: NSTrackingArea?

    init(
        items: [LockPickerItem],
        theme: KeelTheme,
        onHoverIndex: @escaping (Int) -> Void,
        onSelectSymbol: @escaping (String) -> Void
    ) {
        self.items = items
        self.theme = theme
        self.onHoverIndex = onHoverIndex
        self.onSelectSymbol = onSelectSymbol
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private var firstUserIndex: Int? {
        items.firstIndex(where: \.hasSeparatorBefore)
    }

    var preferredHeight: CGFloat {
        let sepH: CGFloat = (firstUserIndex != nil && firstUserIndex != 0) ? KeelMetrics.menuSeparatorHeight : 0
        return CGFloat(items.count) * KeelMetrics.menuItemHeight + sepH
    }

    private func itemFrame(at index: Int) -> CGRect {
        var y = CGFloat(index) * KeelMetrics.menuItemHeight
        if let firstUser = firstUserIndex, firstUser > 0, index >= firstUser {
            y += KeelMetrics.menuSeparatorHeight
        }
        return CGRect(x: 5, y: y, width: max(0, bounds.width - 10), height: KeelMetrics.menuItemHeight)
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

    /// Kept while the menu shows the same stocks: VoiceOver stays on the one it reads.
    private var spoken: [KeelChoiceElement]?

    func spokenRows() -> [KeelChoiceElement] {
        if let spoken {
            for (index, element) in spoken.enumerated() { element.place(at: itemFrame(at: index), in: self) }
            return spoken
        }
        let made = items.indices.map { index in
            let item = items[index]
            return KeelChoiceElement.make(
                label: [item.symbol, item.name].filter { !$0.isEmpty }.joined(separator: ", "), role: .menuItem,
                rect: itemFrame(at: index), in: self, isSelected: item.isChecked,
                onPress: { [weak self] in self?.onSelectSymbol(item.symbol) }
            )
        }
        spoken = made
        return made
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = items.indices.first(where: { itemFrame(at: $0).contains(pt) }) {
            onHoverIndex(idx)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = items.indices.first(where: { itemFrame(at: $0).contains(pt) }) {
            onSelectSymbol(items[idx].symbol)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        guard w > 0 else { return }

        if let firstUser = firstUserIndex, firstUser > 0 {
            let sepY = CGFloat(firstUser) * KeelMetrics.menuItemHeight + floor(KeelMetrics.menuSeparatorHeight * 0.5) + 0.5
            let sep = NSBezierPath()
            sep.lineWidth = 1.0
            sep.move(to: CGPoint(x: 16, y: sepY))
            sep.line(to: CGPoint(x: w - 16, y: sepY))
            theme.separator.setStroke()
            sep.stroke()
        }

        let symFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
        let nameFont = KeelTypography.font(.body, tabularDigits: false)

        for (idx, item) in items.enumerated() {
            let rRect = itemFrame(at: idx)
            let symColor: NSColor
            let nameColor: NSColor
            let checkColor: NSColor

            if item.isHighlighted {
                KeelDrawing.fillRoundedRect(rRect, radius: KeelMetrics.menuHighlightRadius, color: theme.tint)
                symColor = theme.onTint
                nameColor = theme.onTint
                checkColor = theme.onTint
            } else {
                symColor = theme.text.withAlphaComponent(0.92)
                nameColor = theme.glassSecondaryInk
                checkColor = theme.glassInk
            }

            if item.isChecked {
                let checkRect = CGRect(x: rRect.minX + 5, y: rRect.midY - 8, width: 16, height: 16)
                KeelDrawing.drawCheckmark(in: checkRect, lineWidth: 2, color: checkColor)
            }

            let symRect = CGRect(x: rRect.minX + 26, y: rRect.minY, width: 54, height: rRect.height)
            KeelTypography.drawSingleLine(item.symbol, in: symRect, font: symFont, color: symColor, alignment: .left)

            let nameRect = CGRect(
                x: symRect.maxX + 8,
                y: rRect.minY,
                width: max(0, rRect.maxX - 8 - (symRect.maxX + 8)),
                height: rRect.height
            )
            KeelTypography.drawSingleLine(item.name, in: nameRect, font: nameFont, color: nameColor, alignment: .left)
        }
    }
}

@MainActor
private final class PickerDismissBackdropView: KeelFlippedView {
    let onDismiss: () -> Void

    init(onDismiss: @escaping () -> Void) {
        self.onDismiss = onDismiss
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) {
        onDismiss()
    }
}
