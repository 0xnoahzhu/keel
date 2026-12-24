import AppKit
import KeelCore

// MARK: - Centered Opaque Window Sheet Over Dimmed Ground (`scrim` > `sheet`, `GLASS-KIT.md` R4)

/// Modal sheet presentation container drawing a dimmed backdrop scrim and centering an **opaque** Graphite sheet card (`A13` item 5, `GLASS-KIT.md` §1 & R4, `Q-Peek.src.html`).
///
/// Clicking the scrim deliberately does nothing (`APP-KIT.md` §8); `Escape` invokes `onCancel` and `Return` invokes `onConfirm` when armed.
public final class KeelSheetOverlayView: NSView, KeelThemeable {
    public let contentView: NSView

    public var sheetTitle: String? {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var cardSize: CGSize {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var cancelButtonTitle: String? {
        didSet { rebuildFooterButtons() }
    }

    public var confirmButtonTitle: String? {
        didSet { rebuildFooterButtons() }
    }

    public var isConfirmEnabled: Bool {
        didSet { confirmButton?.isEnabled = isConfirmEnabled }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            contentView.applyKeelTheme(theme)
            cancelButton?.theme = theme
            confirmButton?.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onCancel: (() -> Void)?
    public var onConfirm: (() -> Void)?

    private var cancelButton: KeelButton?
    private var confirmButton: KeelButton?
    private let surface: KeelLayerSurfaceView
    private let headPaint = KeelPaintView()
    private var hasToOpen = false

    /// A sheet with a title or buttons of its own: 20 above the title, 20 around the buttons, no lines.
    private static let headHeight: CGFloat = 48
    private static let footHeight: CGFloat = 20 + KeelMetrics.controlHeightMedium + 20

    public init(
        sheetTitle: String? = nil,
        cardSize: CGSize = CGSize(width: 480, height: 360),
        contentView: NSView,
        cancelButtonTitle: String? = nil,
        confirmButtonTitle: String? = nil,
        isConfirmEnabled: Bool = true,
        theme: KeelTheme = .default,
        onCancel: (() -> Void)? = nil,
        onConfirm: (() -> Void)? = nil
    ) {
        self.sheetTitle = sheetTitle
        self.cardSize = cardSize
        self.contentView = contentView
        self.cancelButtonTitle = cancelButtonTitle
        self.confirmButtonTitle = confirmButtonTitle
        self.isConfirmEnabled = isConfirmEnabled
        self.theme = theme
        self.onCancel = onCancel
        self.onConfirm = onConfirm
        self.surface = KeelLayerSurfaceView(kind: nil, theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(surface)
        addSubview(headPaint)
        headPaint.onDraw = { [weak self] _ in self?.drawTitle() }
        addSubview(contentView)
        rebuildFooterButtons()
        takesKeyboard()
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        if let sheetTitle {
            setAccessibilityLabel(sheetTitle)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    public var sheetCardFrame: CGRect {
        let w = min(max(120, bounds.width - 24), cardSize.width)
        let h = min(max(100, bounds.height - 24), cardSize.height)
        return CGRect(
            x: ((bounds.width - w) * 0.5).rounded(),
            y: ((bounds.height - h) * 0.5).rounded(),
            width: w,
            height: h
        )
    }

    /// A button that stays keeps its view and changes its title: a press survives whatever else changes meanwhile.
    private func rebuildFooterButtons() {
        needsLayout = true
        needsDisplay = true
        if let cancelButton, let confirmButton, let cancelButtonTitle, let confirmButtonTitle,
           !cancelButtonTitle.isEmpty, !confirmButtonTitle.isEmpty {
            cancelButton.title = cancelButtonTitle
            confirmButton.title = confirmButtonTitle
            return
        }
        cancelButton?.removeFromSuperview()
        confirmButton?.removeFromSuperview()
        cancelButton = nil
        confirmButton = nil

        if let cancelTitle = cancelButtonTitle, !cancelTitle.isEmpty {
            let btn = KeelButton(
                title: cancelTitle,
                role: .standard,
                size: .medium,
                theme: theme,
                onAction: { [weak self] in self?.onCancel?() }
            )
            addSubview(btn)
            cancelButton = btn
        }
        if let confirmTitle = confirmButtonTitle, !confirmTitle.isEmpty {
            let btn = KeelButton(
                title: confirmTitle,
                role: .primary,
                size: .medium,
                isEnabled: isConfirmEnabled,
                theme: theme,
                onAction: { [weak self] in self?.onConfirm?() }
            )
            addSubview(btn)
            confirmButton = btn
        }
    }

    override public func layout() {
        super.layout()
        let card = sheetCardFrame
        let headerH: CGFloat = (sheetTitle?.isEmpty == false) ? Self.headHeight : 0
        let hasFooter = (cancelButton != nil || confirmButton != nil)
        let footerH: CGFloat = hasFooter ? Self.footHeight : 0

        contentView.frame = CGRect(
            x: card.minX,
            y: card.minY + headerH,
            width: card.width,
            height: max(0, card.height - headerH - footerH)
        )

        if hasFooter {
            var cursorX = card.maxX - 20
            let centerY = card.maxY - footerH * 0.5
            if let confirmButton {
                let s = confirmButton.intrinsicContentSize
                cursorX -= s.width
                confirmButton.frame = CGRect(x: cursorX, y: centerY - s.height * 0.5, width: s.width, height: s.height)
                cursorX -= 8
            }
            if let cancelButton {
                let s = cancelButton.intrinsicContentSize
                cursorX -= s.width
                cancelButton.frame = CGRect(x: cursorX, y: centerY - s.height * 0.5, width: s.width, height: s.height)
            }
        }
        surface.place(in: bounds, card: card, radius: KeelMetrics.sheetCornerRadius, theme: theme)
        headPaint.frame = CGRect(x: card.minX, y: card.minY, width: card.width, height: headerH)
        headPaint.needsDisplay = true
        if hasToOpen, bounds.width > 0 {
            hasToOpen = false
            KeelLayerMotion.comeDown(self, card: card, theme: theme)
        }
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { KeelLayerMotion.noteLeaving(self) }
        super.viewWillMove(toWindow: newWindow)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hasToOpen = KeelLayerMotion.opensNow(self, theme: theme)
        needsLayout = true
    }

    override public func mouseDown(with event: NSEvent) {
        // Intercepts clicks so nothing underneath the scrim receives pointer events (`APP-KIT.md` §8).
    }

    override public func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            // Asked after the store, which hears the key too: Esc closes one thing.
            Task { @MainActor in onCancel?() }
            return
        }
        if (event.keyCode == 36 || event.keyCode == 76), isConfirmEnabled, confirmButton != nil {
            onConfirm?()
            return
        }
        super.keyDown(with: event)
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Dimmed backdrop scrim
        theme.scrim.setFill()
        bounds.fill()
    }

    private func drawTitle() {
        guard let sheetTitle, !sheetTitle.isEmpty else { return }
        KeelTypography.drawSingleLine(
            sheetTitle,
            in: CGRect(x: 20, y: 20, width: max(0, headPaint.bounds.width - 40), height: 16),
            font: KeelTypography.font(.headline),
            color: theme.text,
            alignment: theme.layoutDirection == .rightToLeft ? .right : .left
        )
    }
}

// MARK: - Confirmation Alert View (`ConfirmationAlertOverlay`, `GLASS-KIT.md` R5)

/// Modal confirmation alert built directly from `KeelCore`'s `ConfirmationAlertOverlay` (`portfolio-cancel-order-dark.png`, `LIQUID-GLASS-RULES.md` §9, `A13` item 5).
///
/// Safety rule (`GLASS-KIT.md` R5):
/// - `Return` activates ONLY a button whose `AlertButtonRole` is `.default`.
/// - Irreversible order-cancel alerts carry no `.default` button, so pressing `Return` cancels nothing!
/// - `Escape` (or `⌘.`) triggers the `.cancel` button.
public final class KeelConfirmationAlertView: NSView, KeelThemeable, KeelGlassGround {
    public var overlay: ConfirmationAlertOverlay {
        didSet {
            guard overlay != oldValue else { return }
            setAccessibilityLabel(overlay.title)
            setAccessibilityValue(overlay.message)
            if asksTheSame(as: oldValue) {
                suppressionCheckbox?.state = overlay.isSuppressionChecked ? .on : .off
                needsLayout = true
                words.needsDisplay = true
            } else {
                rebuildAlertControls()
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            suppressionCheckbox?.theme = theme.onGlass
            for btn in buttonViews { btn.theme = theme.onGlass }
            needsLayout = true
            needsDisplay = true
            words.needsDisplay = true
        }
    }

    public var onSelectButton: ((_ buttonId: String, _ isSuppressionChecked: Bool) -> Void)?
    public var onToggleSuppression: ((Bool) -> Void)?

    private var suppressionCheckbox: KeelCheckbox?
    private var buttonViews: [KeelButton] = []
    private let surface: KeelLayerSurfaceView
    private let words = KeelPaintView()
    private var hasToOpen = false

    // Where things stand in the card (`.alert` of the design).
    private static let inset: CGFloat = 16
    private static let headInset: CGFloat = 20
    private static let buttonGap: CGFloat = 8

    public init(
        overlay: ConfirmationAlertOverlay,
        theme: KeelTheme = .default,
        onSelectButton: ((_ buttonId: String, _ isSuppressionChecked: Bool) -> Void)? = nil,
        onToggleSuppression: ((Bool) -> Void)? = nil
    ) {
        self.overlay = overlay
        self.theme = theme
        self.onSelectButton = onSelectButton
        self.onToggleSuppression = onToggleSuppression
        self.surface = KeelLayerSurfaceView(kind: .alert, theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        words.onDraw = { [weak self] _ in self?.drawWords() }
        addSubview(surface)
        addSubview(words)
        setAccessibilityElement(true)
        setAccessibilityRole(.sheet)
        setAccessibilityLabel(overlay.title)
        // Read together with the title when the question opens: which order it is about stands in the message.
        setAccessibilityValue(overlay.message)
        rebuildAlertControls()
        // A question has no field: Return and Esc answer it, and Tab goes through its buttons.
        takesKeyboard(first: { [weak self] in self })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    public var hasDefaultReturnButton: Bool {
        overlay.buttons.contains(where: { $0.role == .default })
    }

    /// The same question with the same answers: its buttons stay, so that a press and its release meet the same view whatever
    /// changes in between. Another question gets buttons of its own, and a press on the old ones answers nothing.
    private func asksTheSame(as old: ConfirmationAlertOverlay) -> Bool {
        overlay.kind == old.kind && overlay.buttons == old.buttons && overlay.suppressionLabel == old.suppressionLabel
            && (overlay.kind != .informational || overlay.title == old.title)
    }

    private func rebuildAlertControls() {
        suppressionCheckbox?.removeFromSuperview()
        suppressionCheckbox = nil
        for b in buttonViews { b.removeFromSuperview() }
        buttonViews.removeAll()

        if let supLabel = overlay.suppressionLabel, !supLabel.isEmpty {
            let chk = KeelCheckbox(
                state: overlay.isSuppressionChecked ? .on : .off,
                labelText: supLabel,
                theme: theme,
                onChange: { [weak self] newState in
                    guard let self else { return }
                    let checked = (newState == .on)
                    self.overlay.isSuppressionChecked = checked
                    self.onToggleSuppression?(checked)
                }
            )
            addSubview(chk)
            suppressionCheckbox = chk
        }

        for spec in overlay.buttons {
            let role: KeelButtonRole
            switch spec.role {
            case .default:
                role = .primary
            case .destructive:
                role = .destructive
            case .cancel, nil:
                role = .standard
            }
            let buttonId = spec.id
            let btn = KeelButton(
                title: spec.title,
                role: role,
                size: .largeCapsule,
                theme: theme.onGlass,
                onAction: { [weak self] in
                    guard let self else { return }
                    self.onSelectButton?(buttonId, self.overlay.isSuppressionChecked)
                }
            )
            addSubview(btn)
            buttonViews.append(btn)
        }

        needsLayout = true
        needsDisplay = true
    }

    public var alertCardFrame: CGRect {
        let cardW = min(max(240, bounds.width - 32), max(KeelMetrics.alertDefaultWidth, widthOfButtons))
        let innerW = cardW - Self.inset * 2
        var cardH = Self.headInset + height(of: overlay.title, style: .headline, width: innerW)
        if !overlay.message.isEmpty { cardH += 6 + height(of: overlay.message, style: .subheadline, width: innerW) }
        if suppressionCheckbox != nil { cardH += 12 + Self.checkboxHeight }
        cardH += 16 + CGFloat(buttonRows) * KeelMetrics.controlHeightLarge + CGFloat(buttonRows - 1) * Self.buttonGap + Self.inset
        return CGRect(
            x: ((bounds.width - cardW) * 0.5).rounded(),
            y: ((bounds.height - cardH) * 0.5).rounded(),
            width: cardW,
            height: ceil(cardH)
        )
    }

    private static let checkboxHeight: CGFloat = 20

    private func height(of text: String, style: KeelTextStyle, width: CGFloat) -> CGFloat {
        ceil((text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: style, color: theme.text, lineBreakMode: .byWordWrapping)
        ).height)
    }

    /// Two answers stand side by side and are equally wide. Where a longer one does not fit, the card grows up to a third;
    /// beyond that, and with three or more, the answers stand below one another.
    private var widthOfButtons: CGFloat {
        guard buttonRows == 1 else { return 0 }
        let widest = buttonViews.map(\.intrinsicContentSize.width).max() ?? 0
        return Self.inset * 2 + widest * CGFloat(buttonViews.count) + Self.buttonGap * CGFloat(max(0, buttonViews.count - 1))
    }

    private var buttonRows: Int {
        guard buttonViews.count > 1 else { return 1 }
        let widest = buttonViews.map(\.intrinsicContentSize.width).max() ?? 0
        let needed = Self.inset * 2 + widest * CGFloat(buttonViews.count) + Self.buttonGap * CGFloat(buttonViews.count - 1)
        return needed <= KeelMetrics.alertDefaultWidth * 4 / 3 ? 1 : buttonViews.count
    }

    override public func layout() {
        super.layout()
        let card = alertCardFrame
        let innerW = card.width - Self.inset * 2
        let high = KeelMetrics.controlHeightLarge
        let rows = buttonRows
        let firstY = card.maxY - Self.inset - CGFloat(rows) * high - CGFloat(rows - 1) * Self.buttonGap

        if let chk = suppressionCheckbox {
            chk.frame = CGRect(x: card.minX + Self.inset, y: firstY - 16 - Self.checkboxHeight, width: innerW, height: Self.checkboxHeight)
        }
        for (index, button) in buttonViews.enumerated() {
            if rows == 1 {
                let count = CGFloat(buttonViews.count)
                let width = (innerW - Self.buttonGap * (count - 1)) / count
                button.frame = CGRect(x: card.minX + Self.inset + CGFloat(index) * (width + Self.buttonGap), y: firstY, width: width, height: high)
            } else {
                // Below one another the answer that does something stands on top, as in the questions of macOS.
                let row = CGFloat(buttonViews.count - 1 - index)
                button.frame = CGRect(x: card.minX + Self.inset, y: firstY + row * (high + Self.buttonGap), width: innerW, height: high)
            }
        }
        surface.place(in: bounds, card: card, radius: KeelMetrics.alertCornerRadius, theme: theme)
        words.frame = card
        words.needsDisplay = true
        if hasToOpen, bounds.width > 0 {
            hasToOpen = false
            for view in subviews {
                KeelLayerMotion.grow(view, from: CGPoint(x: card.midX - view.frame.minX, y: card.midY - view.frame.minY), theme: theme)
            }
        }
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { KeelLayerMotion.noteLeaving(self) }
        super.viewWillMove(toWindow: newWindow)
    }

    override public func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        hasToOpen = KeelLayerMotion.opensNow(self, theme: theme)
        needsLayout = true
    }

    /// The title is the name of the sheet; what the question says besides is drawn, and read here.
    override public func accessibilityChildren() -> [Any]? {
        let card = alertCardFrame
        let text = CGRect(x: card.minX + 20, y: card.minY + 18, width: card.width - 40, height: max(0, card.height - 72))
        let message = overlay.message.isEmpty ? [] : [KeelChoiceElement.text(overlay.message, rect: text, in: self)]
        return message + (super.accessibilityChildren() ?? [])
    }

    override public func mouseDown(with event: NSEvent) {
        // Intercepts scrim clicks.
    }

    // The sheet below a question has fields and lists of its own.
    override public func rightMouseDown(with event: NSEvent) {}
    override public func otherMouseDown(with event: NSEvent) {}
    override public func scrollWheel(with event: NSEvent) {}

    override public func keyDown(with event: NSEvent) {
        if handleKeyEvent(keyCode: event.keyCode, modifiers: event.modifierFlags, characters: event.charactersIgnoringModifiers) {
            return
        }
        super.keyDown(with: event)
    }

    /// Deterministic keyboard handler enforcing R5 (`Return` only triggers `.default`, `Escape` / `⌘.` triggers `.cancel`).
    @discardableResult
    public func handleKeyEvent(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags = [],
        characters: String? = nil
    ) -> Bool {
        // Escape or Command-Period cancels (`LIQUID-GLASS-RULES.md` §9)
        if keyCode == 53 || (modifiers.contains(.command) && characters == ".") {
            if let cancelSpec = overlay.buttons.first(where: { $0.role == .cancel }) ?? (overlay.buttons.count == 1 ? overlay.buttons.first : nil) {
                onSelectButton?(cancelSpec.id, overlay.isSuppressionChecked)
                return true
            }
            return true
        }
        // Return / Enter triggers ONLY `.default` (`GLASS-KIT.md` R5: irreversible order actions have no default button)
        if keyCode == 36 || keyCode == 76 {
            if let defaultSpec = overlay.buttons.first(where: { $0.role == .default }) {
                onSelectButton?(defaultSpec.id, overlay.isSuppressionChecked)
            }
            return true
        }
        return false
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.scrim.setFill()
        bounds.fill()
    }

    private func drawWords() {
        let side: NSTextAlignment = theme.layoutDirection == .rightToLeft ? .right : .left
        let width = max(0, words.bounds.width - Self.inset * 2)
        let title = CGRect(
            x: Self.inset, y: Self.headInset, width: width, height: height(of: overlay.title, style: .headline, width: width)
        )
        KeelTypography.drawWrapped(overlay.title, in: title, style: .headline, color: theme.glassInk, alignment: side)
        guard !overlay.message.isEmpty else { return }
        let message = CGRect(
            x: Self.inset, y: title.maxY + 6, width: width, height: height(of: overlay.message, style: .subheadline, width: width)
        )
        KeelTypography.drawWrapped(overlay.message, in: message, style: .subheadline, color: theme.glassInk, alignment: side)
    }
}
