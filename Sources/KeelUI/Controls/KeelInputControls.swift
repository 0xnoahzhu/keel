import AppKit
import KeelDomain

// MARK: - Internal Borderless AppKit NSTextField Subclass

final class EmbeddedTextInputField: NSTextField {
    var onEscapeKey: (() -> Void)?
    var onArrowVertical: ((Int, NSEvent.ModifierFlags) -> Bool)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, currentEditor() != nil {
            onEscapeKey?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onEscapeKey?()
            return
        }
        if event.keyCode == 126, let onArrowVertical, onArrowVertical(1, event.modifierFlags) {
            return
        }
        if event.keyCode == 125, let onArrowVertical, onArrowVertical(-1, event.modifierFlags) {
            return
        }
        super.keyDown(with: event)
    }
}

// MARK: - Text Field With Error State (`field`, `field.err`, `field-err`)

/// Bordered Graphite text input supporting an optional visible label and inline validation error message (`GLASS-KIT.md` §4.4, `A13` item 2).
public final class KeelTextField: NSView, NSTextFieldDelegate, KeelThemeable {
    public var text: String {
        get { inputField.stringValue }
        set {
            if inputField.stringValue != newValue {
                inputField.stringValue = newValue
                needsDisplay = true
            }
        }
    }

    public var placeholder: String {
        didSet {
            updateFieldStyling()
            if !hasOwnAccessibilityLabel { inputField.setAccessibilityLabel(placeholder) }
        }
    }

    public var labelText: String? {
        didSet {
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var errorText: String? {
        didSet {
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            updateFieldStyling()
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var textAlignment: NSTextAlignment {
        didSet { updateFieldStyling() }
    }

    public var isEnabled: Bool {
        didSet {
            inputField.isEnabled = isEnabled
            inputField.isEditable = isEnabled
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            updateFieldStyling()
            needsDisplay = true
        }
    }

    public var onTextChanged: ((String) -> Void)?
    public var onCommit: ((String) -> Void)?
    /// Return alone. Without it, Return commits the text as leaving the field does.
    public var onReturn: (() -> Void)?
    public var onCancel: (() -> Void)?

    private let inputField = EmbeddedTextInputField()
    private var hasOwnAccessibilityLabel = false

    public init(
        text: String = "",
        placeholder: String = "",
        labelText: String? = nil,
        errorText: String? = nil,
        accessibilityLabel: String? = nil,
        size: KeelControlSize = .medium,
        alignment: NSTextAlignment = .left,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onTextChanged: ((String) -> Void)? = nil,
        onCommit: ((String) -> Void)? = nil,
        onCancel: (() -> Void)? = nil
    ) {
        self.placeholder = placeholder
        self.labelText = labelText
        self.errorText = errorText
        self.controlSize = size
        self.textAlignment = alignment
        self.isEnabled = isEnabled
        self.theme = theme
        self.onTextChanged = onTextChanged
        self.onCommit = onCommit
        self.onCancel = onCancel
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        configureInputField(initialText: text, accessibilityLabel: accessibilityLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    public var hasError: Bool {
        if let errorText, !errorText.isEmpty { return true }
        return false
    }

    /// VoiceOver lands in the editable field inside, so the name belongs there.
    override public func setAccessibilityLabel(_ accessibilityLabel: String?) {
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false
        inputField.setAccessibilityLabel(accessibilityLabel)
    }

    private func configureInputField(initialText: String, accessibilityLabel: String?) {
        inputField.isBordered = false
        inputField.drawsBackground = false
        inputField.focusRingType = .none
        inputField.usesSingleLineMode = true
        inputField.lineBreakMode = .byTruncatingTail
        inputField.delegate = self
        inputField.stringValue = initialText
        inputField.isEnabled = isEnabled
        inputField.isEditable = isEnabled
        hasOwnAccessibilityLabel = accessibilityLabel != nil || labelText != nil
        inputField.setAccessibilityLabel(accessibilityLabel ?? labelText ?? placeholder)
        inputField.onEscapeKey = { [weak self] in
            self?.onCancel?()
        }
        addSubview(inputField)
        updateFieldStyling()
    }

    private func updateFieldStyling() {
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .regular)
        inputField.font = font
        inputField.textColor = isEnabled ? theme.text : theme.muted
        inputField.alignment = textAlignment
        if !placeholder.isEmpty {
            inputField.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [
                    .font: font,
                    .foregroundColor: theme.muted.withAlphaComponent(0.75)
                ]
            )
        } else {
            inputField.placeholderAttributedString = nil
        }
    }

    private var labelHeight: CGFloat {
        (labelText?.isEmpty == false) ? 16 : 0
    }

    private var errorHeight: CGFloat {
        hasError ? 16 : 0
    }

    override public var intrinsicContentSize: NSSize {
        let h = labelHeight + controlSize.height + errorHeight
        return NSSize(width: 140, height: h)
    }

    private var fieldBoxRect: CGRect {
        CGRect(
            x: 0,
            y: labelHeight,
            width: bounds.width,
            height: controlSize.height
        )
    }

    override public func layout() {
        super.layout()
        let box = fieldBoxRect
        let textHeight = ceil(controlSize.fontSize + 4)
        inputField.frame = CGRect(
            x: box.minX + 7,
            y: box.minY + (box.height - textHeight) * 0.5,
            width: max(0, box.width - 14),
            height: textHeight
        )
    }

    public func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(inputField.stringValue)
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        if !isBeingCancelled { onCommit?(inputField.stringValue) }
        needsDisplay = true
    }

    /// Esc ends the editing too, and must not commit what it throws away.
    private var isBeingCancelled = false

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            // A field that has no use for Esc or Return leaves them to the popover or sheet around it.
            guard let onCancel else { return false }
            isBeingCancelled = true
            onCancel()
            isBeingCancelled = false
            return true
        }
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            if let onReturn {
                onReturn()
            } else if let onCommit {
                onCommit(inputField.stringValue)
            } else {
                window?.tryToPerform(commandSelector, with: nil)
            }
            return true
        }
        return false
    }

    override public func draw(_ dirtyRect: NSRect) {
        if let labelText, !labelText.isEmpty {
            let labelRect = CGRect(x: 0, y: 0, width: bounds.width, height: 14)
            KeelTypography.drawSingleLine(
                labelText,
                in: labelRect,
                font: KeelTypography.font(.subheadline, emphasized: true),
                color: theme.muted,
                alignment: theme.layoutDirection == .rightToLeft ? .right : .left
            )
        }

        let box = fieldBoxRect
        let radius = controlSize.cornerRadius
        KeelDrawing.fillRoundedRect(box, radius: radius, color: isEnabled ? theme.sunk : theme.controlSubtleFill)

        let borderColor = hasError ? theme.danger : theme.line
        KeelDrawing.strokeRoundedRect(box, radius: radius, lineWidth: hasError ? 1.25 : 1.0, color: borderColor)

        if let editor = inputField.currentEditor(), window?.firstResponder === editor {
            KeelDrawing.drawFocusRing(box, radius: radius, color: hasError ? theme.danger : theme.focusRing)
        }

        if let errorText, !errorText.isEmpty {
            let errRect = CGRect(x: 0, y: box.maxY + 2, width: bounds.width, height: 14)
            KeelTypography.drawSingleLine(
                errorText,
                in: errRect,
                font: KeelTypography.font(.subheadline),
                color: theme.danger,
                alignment: theme.layoutDirection == .rightToLeft ? .right : .left
            )
        }
    }
}

// MARK: - Number Field With Stepper & Error State (`field.num` + `stepper`)

/// Right-aligned tabular-numeral field with adjacent `−` / `+` stepper buttons and inline error state (`MACOS27-MEASURED.md` §5, `ticket-stock-limit-bracket-dark.png`, `A13` item 2).
public final class KeelNumberField: NSView, NSTextFieldDelegate, KeelThemeable {
    public var value: Double? {
        didSet {
            syncFieldFromValue()
            needsDisplay = true
        }
    }

    public var decimals: Int {
        didSet {
            syncFieldFromValue()
            needsDisplay = true
        }
    }

    public var increment: Double
    public var minimumValue: Double?
    public var maximumValue: Double?

    public var errorText: String? {
        didSet {
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var placeholder: String {
        didSet {
            updateStyling()
            if !hasOwnAccessibilityLabel { inputField.setAccessibilityLabel(placeholder) }
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            updateStyling()
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            inputField.isEnabled = isEnabled
            inputField.isEditable = isEnabled
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            updateStyling()
            needsDisplay = true
        }
    }

    public var onValueChanged: ((Double) -> Void)?
    public var onRawTextCommitted: ((String) -> Void)?
    public var onCancel: (() -> Void)?

    private let inputField = EmbeddedTextInputField()
    private var hasOwnAccessibilityLabel = false

    public init(
        value: Double? = nil,
        decimals: Int = 2,
        increment: Double = 1.0,
        minimumValue: Double? = nil,
        maximumValue: Double? = nil,
        placeholder: String = "",
        errorText: String? = nil,
        accessibilityLabel: String? = nil,
        size: KeelControlSize = .medium,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onValueChanged: ((Double) -> Void)? = nil
    ) {
        self.value = value
        self.decimals = decimals
        self.increment = increment
        self.minimumValue = minimumValue
        self.maximumValue = maximumValue
        self.placeholder = placeholder
        self.errorText = errorText
        self.controlSize = size
        self.isEnabled = isEnabled
        self.theme = theme
        self.onValueChanged = onValueChanged
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setupField(accessibilityLabel: accessibilityLabel)
        syncFieldFromValue()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    public var rawText: String {
        get { inputField.stringValue }
        set {
            inputField.stringValue = newValue
            _ = parseAndApplyText(newValue, notify: false)
        }
    }

    public var hasError: Bool {
        if let errorText, !errorText.isEmpty { return true }
        return false
    }

    /// VoiceOver lands in the editable field inside, so the name belongs there.
    override public func setAccessibilityLabel(_ accessibilityLabel: String?) {
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false
        inputField.setAccessibilityLabel(accessibilityLabel)
    }

    private func setupField(accessibilityLabel: String?) {
        inputField.isBordered = false
        inputField.drawsBackground = false
        inputField.focusRingType = .none
        inputField.usesSingleLineMode = true
        inputField.alignment = .right
        inputField.delegate = self
        inputField.isEnabled = isEnabled
        inputField.isEditable = isEnabled
        hasOwnAccessibilityLabel = accessibilityLabel != nil
        inputField.setAccessibilityLabel(accessibilityLabel ?? placeholder)
        inputField.onEscapeKey = { [weak self] in
            self?.syncFieldFromValue()
            self?.onCancel?()
        }
        inputField.onArrowVertical = { [weak self] dir, mods in
            guard let self, self.isEnabled else { return false }
            self.step(direction: dir, largeStep: mods.contains(.shift))
            return true
        }
        addSubview(inputField)
        updateStyling()
    }

    private func updateStyling() {
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize, weight: .medium, tabularDigits: true)
        inputField.font = font
        inputField.textColor = isEnabled ? theme.text : theme.muted
        if !placeholder.isEmpty {
            inputField.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [
                    .font: font,
                    .foregroundColor: theme.muted.withAlphaComponent(0.75)
                ]
            )
        } else {
            inputField.placeholderAttributedString = nil
        }
    }

    private func syncFieldFromValue() {
        guard let value else {
            inputField.stringValue = ""
            return
        }
        inputField.stringValue = KeelFormat.decimal(value, decimals: decimals)
    }

    /// Steps the numeric value by `direction` (`+1` or `-1`), multiplying by `10` when `largeStep` (`Shift`) is true (`keel-ui.js` `KU.step`).
    @discardableResult
    public func step(direction: Int, largeStep: Bool = false) -> Double? {
        guard isEnabled, direction != 0 else { return value }
        let stepSize = max(1e-6, abs(increment)) * (largeStep ? 10.0 : 1.0)
        let base = value ?? minimumValue ?? 0.0
        var next = base + Double(direction > 0 ? 1 : -1) * stepSize
        next = snapToStep(next, tick: max(1e-6, abs(increment)))
        next = clamp(next)
        value = next
        onValueChanged?(next)
        return next
    }

    @discardableResult
    public func commitCurrentText() -> Bool {
        let raw = inputField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        onRawTextCommitted?(raw)
        return parseAndApplyText(raw, notify: true)
    }

    private func parseAndApplyText(_ raw: String, notify: Bool) -> Bool {
        let normalized = KeelFormat.normalizeMinus(raw)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Double(normalized), parsed.isFinite else {
            return false
        }
        let clamped = clamp(parsed)
        value = clamped
        if notify {
            onValueChanged?(clamped)
        }
        return true
    }

    private func snapToStep(_ v: Double, tick: Double) -> Double {
        guard tick > 0 else { return v }
        let factor = (v / tick).rounded()
        return factor * tick
    }

    private func clamp(_ v: Double) -> Double {
        var out = v
        if let minimumValue { out = max(minimumValue, out) }
        if let maximumValue { out = min(maximumValue, out) }
        return out
    }

    private var stepperWidth: CGFloat { 42 }
    private var stepperGap: CGFloat { 3 }

    private var inputBoxRect: CGRect {
        CGRect(
            x: 0,
            y: 0,
            width: max(40, bounds.width - stepperWidth - stepperGap),
            height: controlSize.height
        )
    }

    private var minusButtonRect: CGRect {
        let startX = inputBoxRect.maxX + stepperGap
        return CGRect(x: startX, y: 0, width: 20, height: controlSize.height)
    }

    private var plusButtonRect: CGRect {
        CGRect(x: minusButtonRect.maxX + 2, y: 0, width: 20, height: controlSize.height)
    }

    override public var intrinsicContentSize: NSSize {
        let h = controlSize.height + (hasError ? 16 : 0)
        return NSSize(width: 132, height: h)
    }

    override public func layout() {
        super.layout()
        let box = inputBoxRect
        let textHeight = ceil(controlSize.fontSize + 4)
        inputField.frame = CGRect(
            x: box.minX + 6,
            y: box.minY + (box.height - textHeight) * 0.5,
            width: max(0, box.width - 12),
            height: textHeight
        )
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let big = event.modifierFlags.contains(.shift)
        if minusButtonRect.contains(pt) {
            _ = step(direction: -1, largeStep: big)
        } else if plusButtonRect.contains(pt) {
            _ = step(direction: 1, largeStep: big)
        }
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        _ = commitCurrentText()
        needsDisplay = true
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            _ = commitCurrentText()
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            syncFieldFromValue()
            guard let onCancel else { return false }
            onCancel()
            return true
        }
        return false
    }

    override public func draw(_ dirtyRect: NSRect) {
        let box = inputBoxRect
        let radius = controlSize.cornerRadius

        KeelDrawing.fillRoundedRect(box, radius: radius, color: isEnabled ? theme.sunk : theme.controlSubtleFill)
        let borderColor = hasError ? theme.danger : theme.line
        KeelDrawing.strokeRoundedRect(box, radius: radius, lineWidth: hasError ? 1.25 : 1.0, color: borderColor)

        if let editor = inputField.currentEditor(), window?.firstResponder === editor {
            KeelDrawing.drawFocusRing(box, radius: radius, color: hasError ? theme.danger : theme.focusRing)
        }

        // Adjacent `-` and `+` stepper buttons (`ticket.css` `.tk-st`)
        let btnFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold)
        let btnFg = isEnabled ? theme.text : theme.muted.withAlphaComponent(0.45)

        for (rect, glyph) in [(minusButtonRect, KeelFormat.minusSign), (plusButtonRect, KeelFormat.plusSign)] {
            KeelDrawing.fillRoundedRect(rect, radius: max(4, radius - 1), color: isEnabled ? theme.controlFill : theme.controlSubtleFill)
            KeelDrawing.strokeRoundedRect(rect, radius: max(4, radius - 1), lineWidth: 1.0, color: theme.line)
            KeelTypography.drawSingleLine(glyph, in: rect, font: btnFont, color: btnFg, alignment: .center)
        }

        if let errorText, !errorText.isEmpty {
            let errRect = CGRect(x: 0, y: box.maxY + 2, width: bounds.width, height: 14)
            KeelTypography.drawSingleLine(
                errorText,
                in: errRect,
                font: KeelTypography.font(.subheadline),
                color: theme.danger,
                alignment: .right
            )
        }
    }
}

// MARK: - Search Field (`field.search` & `tb-search`)

/// Capsule search input for the toolbar, sidebar, or content surface (`MACOS27-MEASURED.md` §2 & §3, `shell-portfolio-dark.png`).
public final class KeelSearchField: NSView, NSTextFieldDelegate, KeelThemeable {
    public enum SurfaceStyle: Sendable, Hashable {
        case content
        case sidebar
        case toolbarGlass
    }

    public var text: String {
        get { inputField.stringValue }
        set {
            if inputField.stringValue != newValue {
                inputField.stringValue = newValue
                needsDisplay = true
            }
        }
    }

    public var placeholder: String {
        didSet {
            updateStyling()
            if !hasOwnAccessibilityLabel { inputField.setAccessibilityLabel(placeholder) }
        }
    }

    /// Optional trailing key-cap hint shown while the field is empty (e.g. `"⌘K"` in the toolbar search field).
    public var shortcutHint: String? {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var surfaceStyle: SurfaceStyle {
        didSet {
            invalidateIntrinsicContentSize()
            updateStyling()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            inputField.isEnabled = isEnabled
            inputField.isEditable = isEnabled
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            updateStyling()
            needsDisplay = true
        }
    }

    public var onTextChanged: ((String) -> Void)?
    public var onSubmit: ((String) -> Void)?
    public var onCancel: (() -> Void)?

    private let inputField = EmbeddedTextInputField()
    private var hasOwnAccessibilityLabel = false

    public init(
        text: String = "",
        placeholder: String = "",
        shortcutHint: String? = nil,
        accessibilityLabel: String? = nil,
        surfaceStyle: SurfaceStyle = .content,
        isEnabled: Bool = true,
        theme: KeelTheme = .default,
        onTextChanged: ((String) -> Void)? = nil,
        onSubmit: ((String) -> Void)? = nil,
        onCancel: (() -> Void)? = nil
    ) {
        self.placeholder = placeholder
        self.shortcutHint = shortcutHint
        self.surfaceStyle = surfaceStyle
        self.isEnabled = isEnabled
        self.theme = theme
        self.onTextChanged = onTextChanged
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        configureField(initialText: text, accessibilityLabel: accessibilityLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    private var fieldHeight: CGFloat {
        switch surfaceStyle {
        case .toolbarGlass: return KeelMetrics.toolbarGroupHeight
        case .sidebar, .content: return KeelMetrics.searchFieldSidebarHeight
        }
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: surfaceStyle == .toolbarGlass ? 232 : 180, height: fieldHeight)
    }

    /// VoiceOver lands in the editable field inside, so the name belongs there.
    override public func setAccessibilityLabel(_ accessibilityLabel: String?) {
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false
        inputField.setAccessibilityLabel(accessibilityLabel)
    }

    private func configureField(initialText: String, accessibilityLabel: String?) {
        inputField.isBordered = false
        inputField.drawsBackground = false
        inputField.focusRingType = .none
        inputField.usesSingleLineMode = true
        inputField.lineBreakMode = .byTruncatingTail
        inputField.delegate = self
        inputField.stringValue = initialText
        inputField.isEnabled = isEnabled
        inputField.isEditable = isEnabled
        inputField.setAccessibilityRole(.textField)
        inputField.setAccessibilitySubrole(.searchField)
        hasOwnAccessibilityLabel = accessibilityLabel != nil
        inputField.setAccessibilityLabel(accessibilityLabel ?? placeholder)
        inputField.onEscapeKey = { [weak self] in
            self?.clearOrCancel()
        }
        addSubview(inputField)
        updateStyling()
    }

    public func clearOrCancel() {
        if !inputField.stringValue.isEmpty {
            inputField.stringValue = ""
            onTextChanged?("")
            needsDisplay = true
        } else {
            onCancel?()
        }
    }

    private func updateStyling() {
        let font = KeelTypography.font(.body)
        inputField.font = font
        inputField.textColor = surfaceStyle == .toolbarGlass ? theme.glassInk : theme.text
        inputField.alignment = theme.layoutDirection == .rightToLeft ? .right : .left
        if !placeholder.isEmpty {
            let phColor = surfaceStyle == .toolbarGlass ? theme.glassSecondaryInk : theme.muted
            inputField.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [
                    .font: font,
                    .foregroundColor: phColor
                ]
            )
        } else {
            inputField.placeholderAttributedString = nil
        }
    }

    private var clearButtonRect: CGRect {
        let size: CGFloat = 18
        let x = theme.layoutDirection == .rightToLeft ? 8 : (bounds.width - size - 8)
        return CGRect(x: x, y: bounds.midY - size * 0.5, width: size, height: size)
    }

    override public func layout() {
        super.layout()
        let leadPad: CGFloat = 30
        let trailPad: CGFloat = (!inputField.stringValue.isEmpty || shortcutHint != nil) ? 34 : 12
        let textH: CGFloat = 18
        let x = theme.layoutDirection == .rightToLeft ? trailPad : leadPad
        inputField.frame = CGRect(
            x: x,
            y: (bounds.height - textH) * 0.5,
            width: max(0, bounds.width - leadPad - trailPad),
            height: textH
        )
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        if !inputField.stringValue.isEmpty && clearButtonRect.insetBy(dx: -3, dy: -3).contains(pt) {
            inputField.stringValue = ""
            onTextChanged?("")
            needsLayout = true
            needsDisplay = true
        }
    }

    public func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(inputField.stringValue)
        needsLayout = true
        needsDisplay = true
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            onSubmit?(inputField.stringValue)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            guard onCancel != nil || !inputField.stringValue.isEmpty else { return false }
            clearOrCancel()
            return true
        }
        return false
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5

        switch surfaceStyle {
        case .toolbarGlass:
            let fill = theme.glassFill(
                for: .capsule,
                isOffscreen: window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency
            )
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: fill)
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.glassBorderRing)
        case .sidebar:
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.controlFill)
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 0.75, color: theme.glassBorderRing)
        case .content:
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.sunk)
            KeelDrawing.strokeRoundedRect(rect, radius: radius, lineWidth: 1.0, color: theme.line)
        }

        if let editor = inputField.currentEditor(), window?.firstResponder === editor {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        let iconX = theme.layoutDirection == .rightToLeft ? (rect.maxX - 24) : 10
        let iconRect = CGRect(x: iconX, y: rect.midY - 6.5, width: 13, height: 13)
        let iconColor = surfaceStyle == .toolbarGlass ? theme.glassSecondaryInk : theme.muted
        KeelDrawing.drawSymbol(named: "magnifyingglass", in: iconRect, pointSize: 12.5, color: iconColor)

        if !inputField.stringValue.isEmpty {
            let clr = clearButtonRect
            KeelDrawing.fillRoundedRect(clr.insetBy(dx: 2, dy: 2), radius: 7, color: theme.controlSubtleFill)
            KeelDrawing.drawCross(in: clr, radius: 2.8, lineWidth: 1.3, color: theme.muted)
        } else if let shortcutHint, !shortcutHint.isEmpty {
            let font = KeelTypography.systemFont(ofSize: 11, weight: .medium)
            let w = KeelTypography.measureSingleLine(shortcutHint, font: font).width + 8
            let x = theme.layoutDirection == .rightToLeft ? 8 : (rect.maxX - w - 8)
            let hintRect = CGRect(x: x, y: rect.midY - 8, width: w, height: 16)
            KeelTypography.drawSingleLine(shortcutHint, in: hintRect, font: font, color: iconColor, alignment: .center)
        }
    }
}
