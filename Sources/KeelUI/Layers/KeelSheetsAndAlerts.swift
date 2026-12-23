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
            needsDisplay = true
        }
    }

    public var onCancel: (() -> Void)?
    public var onConfirm: (() -> Void)?

    private var cancelButton: KeelButton?
    private var confirmButton: KeelButton?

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
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
                size: .largeCapsule,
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
                size: .largeCapsule,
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
        let headerH: CGFloat = (sheetTitle?.isEmpty == false) ? 48 : 0
        let hasFooter = (cancelButton != nil || confirmButton != nil)
        let footerH: CGFloat = hasFooter ? 56 : 0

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
                cursorX -= 10
            }
            if let cancelButton {
                let s = cancelButton.intrinsicContentSize
                cursorX -= s.width
                cancelButton.frame = CGRect(x: cursorX, y: centerY - s.height * 0.5, width: s.width, height: s.height)
            }
        }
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

        // Centered OPAQUE Graphite sheet card (`--panel`, never glass per `GLASS-KIT.md` §1 rule 3)
        let card = sheetCardFrame
        let r = KeelMetrics.sheetCornerRadius
        KeelDrawing.fillRoundedRect(card, radius: r, color: theme.panel)
        KeelDrawing.strokeRoundedRect(card, radius: r, lineWidth: 1.0, color: theme.line)

        if let sheetTitle, !sheetTitle.isEmpty {
            let titleRect = CGRect(x: card.minX + 20, y: card.minY, width: max(0, card.width - 40), height: 48)
            KeelTypography.drawSingleLine(
                sheetTitle,
                in: titleRect,
                font: KeelTypography.font(.title2, emphasized: true),
                color: theme.text,
                alignment: theme.layoutDirection == .rightToLeft ? .right : .left
            )
            let sep = NSBezierPath()
            sep.lineWidth = 1.0
            sep.move(to: CGPoint(x: card.minX, y: card.minY + 48))
            sep.line(to: CGPoint(x: card.maxX, y: card.minY + 48))
            theme.separator.setStroke()
            sep.stroke()
        }

        if cancelButton != nil || confirmButton != nil {
            let sep = NSBezierPath()
            sep.lineWidth = 1.0
            sep.move(to: CGPoint(x: card.minX, y: card.maxY - 56))
            sep.line(to: CGPoint(x: card.maxX, y: card.maxY - 56))
            theme.separator.setStroke()
            sep.stroke()
        }
    }
}

// MARK: - Confirmation Alert View (`ConfirmationAlertOverlay`, `GLASS-KIT.md` R5)

/// Modal confirmation alert built directly from `KeelCore`'s `ConfirmationAlertOverlay` (`portfolio-cancel-order-dark.png`, `LIQUID-GLASS-RULES.md` §9, `A13` item 5).
///
/// Safety rule (`GLASS-KIT.md` R5):
/// - `Return` activates ONLY a button whose `AlertButtonRole` is `.default`.
/// - Irreversible order-cancel alerts carry no `.default` button, so pressing `Return` cancels nothing!
/// - `Escape` (or `⌘.`) triggers the `.cancel` button.
public final class KeelConfirmationAlertView: NSView, KeelThemeable {
    public var overlay: ConfirmationAlertOverlay {
        didSet {
            guard overlay != oldValue else { return }
            setAccessibilityLabel(overlay.title)
            setAccessibilityValue(overlay.message)
            if asksTheSame(as: oldValue) {
                suppressionCheckbox?.state = overlay.isSuppressionChecked ? .on : .off
                needsLayout = true
                needsDisplay = true
            } else {
                rebuildAlertControls()
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            suppressionCheckbox?.theme = theme
            for btn in buttonViews { btn.theme = theme }
            needsDisplay = true
        }
    }

    public var onSelectButton: ((_ buttonId: String, _ isSuppressionChecked: Bool) -> Void)?
    public var onToggleSuppression: ((Bool) -> Void)?

    private var suppressionCheckbox: KeelCheckbox?
    private var buttonViews: [KeelButton] = []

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
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
                theme: theme,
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
        let cardW = min(max(240, bounds.width - 32), KeelMetrics.alertDefaultWidth)
        let innerW = cardW - 40
        let titleBounds = (overlay.title as NSString).boundingRect(
            with: CGSize(width: innerW, height: 200),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .title3, color: theme.text, emphasized: true, lineBreakMode: .byWordWrapping)
        )
        let msgBounds = (overlay.message as NSString).boundingRect(
            with: CGSize(width: innerW, height: 300),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .callout, color: theme.muted, lineBreakMode: .byWordWrapping)
        )
        var cardH: CGFloat = 20 + ceil(titleBounds.height) + 8
        if !overlay.message.isEmpty {
            cardH += ceil(msgBounds.height) + 12
        }
        if suppressionCheckbox != nil {
            cardH += 28
        }
        cardH += 34 + 18

        return CGRect(
            x: ((bounds.width - cardW) * 0.5).rounded(),
            y: ((bounds.height - cardH) * 0.5).rounded(),
            width: cardW,
            height: cardH
        )
    }

    override public func layout() {
        super.layout()
        let card = alertCardFrame
        let btnY = card.maxY - 18 - KeelControlSize.largeCapsule.height

        if let chk = suppressionCheckbox {
            chk.frame = CGRect(x: card.minX + 20, y: btnY - 30, width: card.width - 40, height: 22)
        }

        guard !buttonViews.isEmpty else { return }
        let gap: CGFloat = 10
        let equalW = max(92, floor((card.width - 40 - gap * CGFloat(buttonViews.count - 1)) / CGFloat(buttonViews.count)))
        var x = card.minX + 20
        for btn in buttonViews {
            btn.frame = CGRect(x: x, y: btnY, width: equalW, height: KeelControlSize.largeCapsule.height)
            x += equalW + gap
        }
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

        let card = alertCardFrame
        let r = KeelMetrics.alertCornerRadius
        let fill = theme.glassFill(
            for: .alert,
            isOffscreen: window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency
        )
        KeelDrawing.fillRoundedRect(card, radius: r, color: fill)
        KeelDrawing.strokeRoundedRect(card, radius: r, lineWidth: 1.0, color: theme.glassBorderRing)

        let innerX = card.minX + 20
        let innerW = max(0, card.width - 40)
        var y = card.minY + 18

        let titleUsed = KeelTypography.drawWrapped(
            overlay.title,
            in: CGRect(x: innerX, y: y, width: innerW, height: 120),
            style: .title3,
            color: theme.glassInk,
            emphasized: true,
            alignment: theme.layoutDirection == .rightToLeft ? .right : .left
        )
        y += titleUsed + 6

        if !overlay.message.isEmpty {
            KeelTypography.drawWrapped(
                overlay.message,
                in: CGRect(x: innerX, y: y, width: innerW, height: max(0, card.maxY - y - 54)),
                style: .callout,
                color: theme.glassSecondaryInk,
                alignment: theme.layoutDirection == .rightToLeft ? .right : .left
            )
        }
    }
}
