import AppKit
import KeelDomain

// MARK: - Internal Borderless AppKit NSTextField Subclass

extension NSTextField {
    /// While a field is edited AppKit begins the editing anew when its look is set, also to the same: it selects all, and reports
    /// that the editing has ended. Only what is really different is set.
    public func applyLook(
        font: NSFont, color: NSColor, alignment: NSTextAlignment, placeholder: String, placeholderColor: NSColor,
        placeholderFont: NSFont? = nil
    ) {
        if self.font != font { self.font = font }
        if textColor?.looksLike(color) != true { textColor = color }
        if self.alignment != alignment { self.alignment = alignment }
        let hint = placeholder.isEmpty ? nil : NSAttributedString(
            string: placeholder,
            attributes: [
                .font: placeholderFont ?? font,
                .foregroundColor: placeholderColor,
                .paragraphStyle: KeelTypography.placeholderParagraph(alignment)
            ]
        )
        if !Self.isSameHint(placeholderAttributedString, hint) { placeholderAttributedString = hint }
    }

    private static func isSameHint(_ one: NSAttributedString?, _ other: NSAttributedString?) -> Bool {
        guard let one, let other, one.length > 0, other.length > 0 else { return (one?.length ?? 0) == (other?.length ?? 0) }
        let (left, right) = (one.attributes(at: 0, effectiveRange: nil), other.attributes(at: 0, effectiveRange: nil))
        guard one.string == other.string,
              left[.font] as? NSFont == right[.font] as? NSFont,
              left[.paragraphStyle] as? NSParagraphStyle == right[.paragraphStyle] as? NSParagraphStyle,
              let ink = left[.foregroundColor] as? NSColor, let otherInk = right[.foregroundColor] as? NSColor else { return false }
        return ink.looksLike(otherInk)
    }

    /// VoiceOver asks the cell of a field, and the cell does not know what the field is called.
    public func setSpokenName(_ name: String?) {
        setAccessibilityLabel(name)
        cell?.setAccessibilityLabel(name)
    }
}

extension NSColor {
    /// Whether both draw the same in light, in dark and with more contrast. The colours of the theme are made anew every time they
    /// are asked for, and AppKit calls two of them different although they are the same.
    func looksLike(_ other: NSColor) -> Bool {
        if self == other { return true }
        return [NSAppearance.Name.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua].allSatisfy { name in
            var colors: [NSColor?] = []
            NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
                colors = [self, other].map { $0.usingColorSpace(.sRGB) }
            }
            return colors.count == 2 && colors[0] != nil && colors[0] == colors[1]
        }
    }
}

@MainActor
final class EmbeddedTextInputField: NSTextField {
    var onEscapeKey: (() -> Void)?

    /// AppKit ends the editing and begins it anew, with all the text selected, when the look or the size of the field changes. The person
    /// has not left the field then, and goes on typing where they were.
    private(set) var isBegunAnew = false

    func keepsEditing(during change: () -> Void) {
        guard let editor = currentEditor(), !isBegunAnew else {
            change()
            return
        }
        let selection = editor.selectedRange
        isBegunAnew = true
        change()
        currentEditor()?.selectedRange = selection
        isBegunAnew = false
    }

    override func setFrameSize(_ newSize: NSSize) {
        keepsEditing { super.setFrameSize(newSize) }
    }

    /// Esc is meant for the field that is being edited, not for every field of the window.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.keyCode == 53, currentEditor() != nil {
            onEscapeKey?()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    func apply(isEnabled: Bool) {
        if self.isEnabled != isEnabled { self.isEnabled = isEnabled }
        if isEditable != isEnabled { isEditable = isEnabled }
    }

    /// Up and Down as steps, and whether Shift is held; `nil` for every other command.
    static func verticalStep(of command: Selector) -> (direction: Int, isLarge: Bool)? {
        switch command {
        case #selector(NSResponder.moveUp(_:)): (1, false)
        case #selector(NSResponder.moveDown(_:)): (-1, false)
        case #selector(NSResponder.moveUpAndModifySelection(_:)): (1, true)
        case #selector(NSResponder.moveDownAndModifySelection(_:)): (-1, true)
        default: nil
        }
    }
}

extension KeelControlSize {
    /// Where the field of AppKit begins in its box, so that the text stands 6 (small) or 7 from the edge: the cell adds 2 of its own.
    var fieldInset: CGFloat { self == .mini || self == .small ? 4 : 5 }
}

/// A view that draws what a picture for somebody else must not show, such as the address in the line of the connection (`A120`).
@MainActor
public protocol KeelPrivateParts: NSView {
    /// In the view's own points.
    var privateParts: [CGRect] { get }
    var coverColor: NSColor { get }
}

extension KeelTextField {
    /// Paints over what stands in the private fields of `view`, on a picture that was just taken of it. macOS draws the text of a field, and
    /// the text that is being typed, by itself: there it cannot be left out.
    @MainActor
    public static func coverPrivate(in view: NSView, on picture: NSBitmapImageRep) {
        guard let context = NSGraphicsContext(bitmapImageRep: picture)?.cgContext, view.bounds.width > 0, view.bounds.height > 0 else { return }
        // The context counts in the points of the picture, from the bottom.
        var waiting = [view]
        func cover(_ part: CGRect, of next: NSView, with color: NSColor) {
            var place = next.convert(part, to: view)
            if view.isFlipped { place.origin.y = view.bounds.height - place.maxY }
            context.setFillColor(color.cgColor)
            context.fill(place.insetBy(dx: 2, dy: 2))
        }
        while let next = waiting.popLast() {
            waiting += next.subviews
            if let drawn = next as? any KeelPrivateParts, !next.isHiddenOrHasHiddenAncestor {
                for part in drawn.privateParts { cover(part, of: next, with: drawn.coverColor) }
            }
            guard let field = next as? KeelTextField, field.isPrivate, !field.isHiddenOrHasHiddenAncestor else { continue }
            cover(field.bounds, of: field, with: field.theme.muted)
        }
        context.flush()
    }
}

// MARK: - Text Field With Error State (`field`, `field.err`, `field-err`)

/// Bordered Graphite text input supporting an optional visible label and inline validation error message (`GLASS-KIT.md` §4.4, `A13` item 2).
public final class KeelTextField: NSView, NSTextFieldDelegate, KeelThemeable, KeelFieldControl {
    var fieldForKeyboard: NSTextField { inputField }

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
            if !hasOwnAccessibilityLabel { inputField.setSpokenName(placeholder) }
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
            inputField.apply(isEnabled: isEnabled)
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateFieldStyling()
            needsDisplay = true
        }
    }

    /// The size of the text where it is not that of the control: 12 in the questions of the lock screen.
    public var textSize: CGFloat? {
        didSet {
            updateFieldStyling()
            needsLayout = true
        }
    }

    /// Only the text, for a field that lies in something with a ground of its own, as the name of a set of charts does.
    public var isBare = false {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    /// A picture that somebody else may see does not show what is typed here (`KeelTextField.cover`).
    public var isPrivate = false

    public var onTextChanged: ((String) -> Void)?
    /// Return, and nothing else.
    public var onCommit: ((String) -> Void)?
    /// The person went elsewhere, with Tab or with a click. A field that is taken away, or whose surface closes, was not left.
    public var onLeave: ((String) -> Void)?
    /// Up (-1) or Down (1), for a list of results below the field; false leaves the key to the field.
    public var onMoveInResults: ((Int) -> Bool)?
    /// Up is 1 and Down is -1; with Shift the step is large.
    public var onStep: ((_ direction: Int, _ isLarge: Bool) -> Void)?
    public var onCancel: (() -> Void)?

    private var isLeavingWindow = false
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
        inputField.setSpokenName(accessibilityLabel)
    }

    /// The field inside is what VoiceOver stands on.
    override public func setAccessibilityHelp(_ accessibilityHelp: String?) {
        inputField.setAccessibilityHelp(accessibilityHelp)
        inputField.cell?.setAccessibilityHelp(accessibilityHelp)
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
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false || labelText?.isEmpty == false
        inputField.setSpokenName(accessibilityLabel ?? labelText ?? placeholder)
        inputField.onEscapeKey = { [weak self] in
            Task { @MainActor in self?.onCancel?() }
        }
        addSubview(inputField)
        updateFieldStyling()
    }

    private func updateFieldStyling() {
        let font = KeelTypography.systemFont(ofSize: textSize ?? controlSize.fontSize, weight: .regular)
        inputField.keepsEditing {
            inputField.applyLook(
                font: font,
                color: isEnabled ? theme.text : theme.text.faded(by: 0.4),
                alignment: textAlignment,
                placeholder: placeholder,
                placeholderColor: theme.glassSecondaryInk
            )
        }
    }

    private var labelHeight: CGFloat {
        (labelText?.isEmpty == false) ? 18 : 0
    }

    private var errorHeight: CGFloat {
        hasError ? 18 : 0
    }

    override public var intrinsicContentSize: NSSize {
        let h = labelHeight + controlSize.height + errorHeight
        return NSSize(width: 140, height: h)
    }

    private var fieldBoxRect: CGRect {
        let spare = max(0, bounds.height - labelHeight - controlSize.height - errorHeight)
        return CGRect(
            x: 0,
            y: labelHeight + (spare * 0.5).rounded(.down),
            width: bounds.width,
            height: controlSize.height
        )
    }

    override public func layout() {
        super.layout()
        let box = fieldBoxRect
        let textHeight = ceil((textSize ?? controlSize.fontSize) + 4)
        inputField.frame = CGRect(
            x: box.minX + (isBare ? 0 : controlSize.fieldInset),
            y: box.minY + (box.height - textHeight) * 0.5,
            width: max(0, box.width - (isBare ? 0 : controlSize.fieldInset * 2)),
            height: textHeight
        )
    }

    /// The whole box takes the click, not only the line of text in it.
    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        let isInBox = fieldBoxRect.contains(convert(point, from: superview))
        return hit === self && isEnabled && isInBox ? inputField : hit
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        isLeavingWindow = newWindow == nil
    }

    public func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(inputField.stringValue)
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        needsDisplay = true
        guard !isLeavingWindow, !isBeingCancelled, !inputField.isBegunAnew, let window, KeelKeyboard.of(window).wasLeft(self) else { return }
        onLeave?(inputField.stringValue)
    }

    /// Esc ends the editing too; that is not leaving the field.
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
            if let onCommit {
                onCommit(inputField.stringValue)
            } else {
                window?.tryToPerform(commandSelector, with: nil)
            }
            return true
        }
        if let onMoveInResults, let step = EmbeddedTextInputField.verticalStep(of: commandSelector) {
            return onMoveInResults(-step.direction)
        }
        if let onStep, let step = EmbeddedTextInputField.verticalStep(of: commandSelector) {
            onStep(step.direction, step.isLarge)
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
                font: KeelTypography.font(.subheadline),
                color: theme.muted,
                alignment: .left
            )
        }

        guard !isBare else { return }
        let box = fieldBoxRect
        let radius = controlSize.cornerRadius
        KeelDrawing.drawField(box, radius: radius, hasError: hasError, isEnabled: isEnabled, theme: theme)

        if let editor = inputField.currentEditor(), window?.firstResponder === editor {
            KeelDrawing.drawFocusRing(box, radius: radius, color: theme.focusRing)
        }

        if let errorText, !errorText.isEmpty {
            let errRect = CGRect(x: 0, y: box.maxY + 4, width: bounds.width, height: 14)
            KeelTypography.drawSingleLine(
                errorText,
                in: errRect,
                font: KeelTypography.font(.subheadline),
                color: theme.danger,
                alignment: .left
            )
        }
    }
}

// MARK: - Number Field With Stepper & Error State (`field.num` + `stepper`)

/// Right-aligned tabular-numeral field with adjacent `−` / `+` stepper buttons and inline error state (`MACOS27-MEASURED.md` §5, `ticket-stock-limit-bracket-dark.png`, `A13` item 2).
public final class KeelNumberField: NSView, NSTextFieldDelegate, KeelThemeable, KeelFieldControl {
    var fieldForKeyboard: NSTextField { inputField }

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
            if !hasOwnAccessibilityLabel { inputField.setSpokenName(placeholder) }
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
            guard isEnabled != oldValue else { return }
            inputField.apply(isEnabled: isEnabled)
            updateStepperGlass()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateStyling()
            updateStepperGlass()
            needsDisplay = true
        }
    }

    public var onValueChanged: ((Double) -> Void)?
    public var onRawTextCommitted: ((String) -> Void)?
    public var onCancel: (() -> Void)?

    private let inputField = EmbeddedTextInputField()
    private let stepperGlass: KeelGlassBody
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
        self.stepperGlass = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        stepperGlass.onDraw = { [weak self] rect in self?.drawStepperOnGlass(in: rect) }
        addSubview(stepperGlass)
        setupField(accessibilityLabel: accessibilityLabel)
        updateStepperGlass()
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
        inputField.setSpokenName(accessibilityLabel)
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
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false
        inputField.setSpokenName(accessibilityLabel ?? placeholder)
        inputField.onEscapeKey = { [weak self] in
            self?.syncFieldFromValue()
            Task { @MainActor in self?.onCancel?() }
        }
        addSubview(inputField)
        updateStyling()
    }

    private func updateStyling() {
        let font = KeelTypography.systemFont(ofSize: controlSize.fontSize, tabularDigits: true)
        inputField.keepsEditing {
            inputField.applyLook(
                font: font,
                color: isEnabled ? theme.text : theme.text.faded(by: 0.4),
                alignment: .right,
                placeholder: placeholder,
                placeholderColor: theme.glassSecondaryInk
            )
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
    /// The step button under the pointer that is held down: -1 or 1.
    private var pressedStep = 0 {
        didSet {
            guard pressedStep != oldValue else { return }
            stepperGlass.needsDisplay = true
        }
    }

    private var inputBoxRect: CGRect {
        let spare = max(0, bounds.height - controlSize.height - (hasError ? 18 : 0))
        return CGRect(
            x: 0,
            y: (spare * 0.5).rounded(.down),
            width: max(40, bounds.width - stepperWidth - stepperGap),
            height: controlSize.height
        )
    }

    private var stepperCapsuleRect: CGRect {
        CGRect(x: inputBoxRect.maxX + stepperGap, y: inputBoxRect.midY - 10, width: stepperWidth, height: 20)
    }

    private var minusButtonRect: CGRect {
        let capsule = stepperCapsuleRect
        return CGRect(x: capsule.minX, y: capsule.minY, width: capsule.width * 0.5, height: capsule.height)
    }

    private var plusButtonRect: CGRect {
        let capsule = stepperCapsuleRect
        return CGRect(x: capsule.midX, y: capsule.minY, width: capsule.width * 0.5, height: capsule.height)
    }

    private func updateStepperGlass() {
        stepperGlass.theme = theme
        stepperGlass.isUsable = isEnabled
        stepperGlass.plainFill = isEnabled ? nil : theme.controlSubtleFill.faded(by: 0.6)
        stepperGlass.needsDisplay = true
    }

    private func drawStepperOnGlass(in rect: CGRect) {
        guard !rect.isNull, rect.width > 0, rect.height > 0 else { return }
        let halfW = rect.width * 0.5
        let minus = CGRect(x: 0, y: 0, width: halfW, height: rect.height)
        let plus = CGRect(x: halfW, y: 0, width: rect.width - halfW, height: rect.height)
        if isEnabled, pressedStep != 0 {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: rect, xRadius: rect.height * 0.5, yRadius: rect.height * 0.5).addClip()
            (stepperGlass.isPlain ? theme.glassPress : theme.glassGlow).setFill()
            (pressedStep < 0 ? minus : plus).fill(using: .sourceOver)
            NSGraphicsContext.restoreGraphicsState()
        }
        theme.glassDivider.faded(by: isEnabled ? 1 : 0.4).setFill()
        CGRect(x: floor(halfW), y: 4, width: 0.5, height: max(0, rect.height - 8)).fill(using: .sourceOver)
        let ink = isEnabled ? theme.glassInk : theme.faint.faded(by: 0.6)
        KeelDrawing.drawStepSign(in: minus, isPlus: false, color: ink)
        KeelDrawing.drawStepSign(in: plus, isPlus: true, color: ink)
    }

    override public func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: [inputField])
    }

    override public var intrinsicContentSize: NSSize {
        let h = controlSize.height + (hasError ? 18 : 0)
        return NSSize(width: 132, height: h)
    }

    override public func layout() {
        super.layout()
        let box = inputBoxRect
        let textHeight = ceil(controlSize.fontSize + 4)
        inputField.frame = CGRect(
            x: box.minX + controlSize.fieldInset,
            y: box.minY + (box.height - textHeight) * 0.5,
            width: max(0, box.width - controlSize.fieldInset * 2),
            height: textHeight
        )
        let cap = stepperCapsuleRect
        let stepperFrame = (!bounds.isNull && bounds.width > 0 && bounds.height > 0) ? cap : .zero
        if stepperGlass.frame != stepperFrame { stepperGlass.frame = stepperFrame }
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        let pt = convert(event.locationInWindow, from: nil)
        let big = event.modifierFlags.contains(.shift)
        if minusButtonRect.contains(pt) {
            pressedStep = -1
            _ = step(direction: -1, largeStep: big)
        } else if plusButtonRect.contains(pt) {
            pressedStep = 1
            _ = step(direction: 1, largeStep: big)
        }
    }

    override public func mouseUp(with event: NSEvent) {
        pressedStep = 0
    }

    /// The whole box takes the click, not only the line of text in it.
    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === self && isEnabled && inputBoxRect.contains(convert(point, from: superview)) ? inputField : hit
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        guard !inputField.isBegunAnew else { return }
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
        if isEnabled, let key = EmbeddedTextInputField.verticalStep(of: commandSelector) {
            _ = parseAndApplyText(inputField.stringValue, notify: false)
            step(direction: key.direction, largeStep: key.isLarge)
            return true
        }
        return false
    }

    override public func draw(_ dirtyRect: NSRect) {
        let box = inputBoxRect
        let radius = controlSize.cornerRadius

        KeelDrawing.drawField(box, radius: radius, hasError: hasError, isEnabled: isEnabled, theme: theme)

        if let editor = inputField.currentEditor(), window?.firstResponder === editor {
            KeelDrawing.drawFocusRing(box, radius: radius, color: theme.focusRing)
        }

        if let errorText, !errorText.isEmpty {
            let errRect = CGRect(x: 0, y: box.maxY + 4, width: bounds.width, height: 14)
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
public final class KeelSearchField: NSView, NSTextFieldDelegate, KeelThemeable, KeelFieldControl {
    var fieldForKeyboard: NSTextField { inputField }

    public enum SurfaceStyle: Sendable, Hashable {
        case content
        case sidebar
        /// Flat, in the toolbar (A60).
        case toolbar
        /// The same field without a ground of its own: the first line of the panel that opens on it.
        case panel
        /// A small flat field like the others of a page (`.field.sm`), as the search of History is.
        case flat
    }

    /// In a sheet with small controls the words are small too; the capsule keeps its height.
    public var hasSmallText = false {
        didSet {
            updateStyling()
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Off where the field stands alone in a small popover: Esc closes that.
    public var offersToClear = true {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    public var text: String {
        get { inputField.stringValue }
        set {
            if inputField.stringValue != newValue {
                inputField.stringValue = newValue
                // The cross needs its room at the end, or the field takes its click.
                needsLayout = true
                needsDisplay = true
            }
        }
    }

    public var placeholder: String {
        didSet {
            updateStyling()
            guard !hasOwnAccessibilityLabel else { return }
            inputField.setSpokenName(placeholder)
            if onOpenPanel != nil { super.setAccessibilityLabel(placeholder) }
        }
    }

    /// Optional trailing key-cap hint shown while the field is empty (e.g. `"⌘K"` in the toolbar search field).
    public var shortcutHint: String? {
        didSet {
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Glass capsule backing when set (used by the title row of Keyboard Shortcuts; `.toolbar` always uses glass).
    public var usesGlass = false {
        didSet {
            guard usesGlass != oldValue else { return }
            syncGlassHierarchy()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var surfaceStyle: SurfaceStyle {
        didSet {
            invalidateIntrinsicContentSize()
            syncGlassHierarchy()
            updateStyling()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            inputField.apply(isEnabled: isEnabled && onOpenPanel == nil)
            updateGlassBody()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            updateGlassBody()
            updateStyling()
            needsDisplay = true
        }
    }

    public var onTextChanged: ((String) -> Void)?
    public var onSubmit: ((String) -> Void)?
    public var onCancel: (() -> Void)?
    /// Up (-1) or Down (1), for the list of results below the field; false leaves the key to the field.
    public var onMoveInResults: ((Int) -> Bool)?
    /// The field only shows where to search: a click, Return or Space opens the panel that has the real field, and nothing is typed here.
    public var onOpenPanel: (() -> Void)? {
        didSet {
            inputField.apply(isEnabled: isEnabled && onOpenPanel == nil)
            inputField.setAccessibilityElement(onOpenPanel == nil)
            setAccessibilityElement(onOpenPanel != nil)
            setAccessibilityRole(.button)
            super.setAccessibilityLabel(inputField.accessibilityLabel())
            updateGlassBody()
            updateStyling()
        }
    }

    private let inputField = EmbeddedTextInputField()
    private var glassBody: KeelGlassBody?
    private var focusOverlay: KeelPaintView?
    private var hasOwnAccessibilityLabel = false
    private var isHovered = false
    private var hoverArea: NSTrackingArea?

    private static let focusPad: CGFloat = 6
    private var hasGlass: Bool { surfaceStyle == .toolbar || usesGlass }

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
        configureField(initialText: text, accessibilityLabel: accessibilityLabel)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    private var isInToolbar: Bool { surfaceStyle == .toolbar || surfaceStyle == .panel }

    private var fieldHeight: CGFloat {
        switch surfaceStyle {
        case .toolbar, .panel: return KeelMetrics.toolbarGroupHeight
        case .sidebar, .content: return KeelMetrics.searchFieldSidebarHeight
        case .flat: return KeelMetrics.controlHeightSmall
        }
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: isInToolbar ? 440 : surfaceStyle == .flat ? 112 : 180, height: fieldHeight)
    }

    private var textSize: CGFloat { surfaceStyle == .flat || hasSmallText ? 11 : 13 }

    /// The icon in its box, and where the words begin.
    private var iconLook: (x: CGFloat, box: CGFloat, textX: CGFloat) {
        switch surfaceStyle {
        case .toolbar, .panel: (9, 17, 31.5)
        case .sidebar, .content: (9, 16, 31)
        case .flat: (6, 13, 24)
        }
    }

    /// VoiceOver lands in the editable field inside, so the name belongs there.
    override public func setAccessibilityLabel(_ accessibilityLabel: String?) {
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false
        inputField.setSpokenName(accessibilityLabel)
        if onOpenPanel != nil { super.setAccessibilityLabel(accessibilityLabel) }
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
        // A name that is only the placeholder goes with it into another language.
        hasOwnAccessibilityLabel = accessibilityLabel?.isEmpty == false && accessibilityLabel != placeholder
        inputField.setSpokenName(accessibilityLabel ?? placeholder)
        inputField.onEscapeKey = { [weak self] in
            self?.clearOrCancel()
        }
        addSubview(inputField)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self, clearHover, self.isHovered else { return }
            self.isHovered = false
            self.needsDisplay = true
        }
        syncGlassHierarchy()
        updateStyling()
    }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            glassBody?.needsDisplay = true
            focusOverlay?.needsDisplay = true
        }
    }

    override public func accessibilityChildren() -> [Any]? {
        onOpenPanel != nil ? [] : super.accessibilityChildren()
    }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { focusOverlay?.needsDisplay = true; needsDisplay = true }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { focusOverlay?.needsDisplay = true; needsDisplay = true }
        return ok
    }

    private func syncGlassHierarchy() {
        if !hasGlass {
            glassBody?.removeFromSuperview()
            focusOverlay?.removeFromSuperview()
            glassBody = nil
            focusOverlay = nil
            return
        }
        wantsLayer = true
        if glassBody == nil {
            let body = KeelGlassBody(cornerRadius: nil, isInteractive: onOpenPanel != nil, theme: theme)
            body.onDraw = { [weak self] rect in self?.drawGlassChrome(in: rect) }
            addSubview(body, positioned: .below, relativeTo: inputField)
            glassBody = body
        }
        if focusOverlay == nil {
            let overlay = KeelPaintView()
            overlay.wantsLayer = true
            overlay.onDraw = { [weak self] rect in self?.drawGlassFocusRing(in: rect) }
            addSubview(overlay, positioned: .above, relativeTo: inputField)
            focusOverlay = overlay
        }
        updateGlassBody()
    }

    private func updateGlassBody() {
        guard let glassBody else { return }
        glassBody.theme = theme
        glassBody.isUsable = isEnabled
        glassBody.isInteractive = onOpenPanel != nil
        glassBody.plainFill = isEnabled ? nil : theme.controlSubtleFill.faded(by: 0.6)
        glassBody.needsDisplay = true
        focusOverlay?.needsDisplay = true
    }

    /// Esc closes the popover the field stands in, also when something has been typed. Elsewhere it empties the field first.
    public var cancelsAtOnce = false

    public func clearOrCancel() {
        if !cancelsAtOnce, !inputField.stringValue.isEmpty {
            inputField.stringValue = ""
            onTextChanged?("")
            needsDisplay = true
        } else {
            Task { @MainActor in onCancel?() }
        }
    }

    private func updateStyling() {
        let font = KeelTypography.systemFont(ofSize: textSize, weight: isInToolbar ? .medium : .regular)
        inputField.setAccessibilityPlaceholderValue(placeholder)
        needsDisplay = true
        inputField.keepsEditing {
            inputField.applyLook(
                font: font,
                color: isInToolbar ? theme.glassInk : theme.text,
                alignment: .left,
                placeholder: "",
                placeholderColor: theme.glassSecondaryInk
            )
        }
    }

    /// The field draws its placeholder itself: AppKit draws the text of its fields heavier than all other text of a window, and beside
    /// the words around it the placeholder looked bold.
    private func drawPlaceholder() {
        guard inputField.stringValue.isEmpty, (inputField.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        KeelTypography.drawSingleLine(
            placeholder, in: inputField.frame.insetBy(dx: 2, dy: 0),
            font: KeelTypography.systemFont(ofSize: textSize, weight: surfaceStyle == .flat ? .regular : .medium),
            color: theme.glassSecondaryInk, alignment: .left
        )
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        hoverArea = nil
        guard surfaceStyle == .toolbar else { return }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    private var clearButtonRect: CGRect {
        let size: CGFloat = 18
        let x = bounds.width - size - 8
        return CGRect(x: x, y: bounds.midY - size * 0.5, width: size, height: size)
    }

    /// The mark of the key at the end of an empty field; the placeholder ends before it.
    private var shortcutHintWidth: CGFloat? {
        guard let shortcutHint, !shortcutHint.isEmpty else { return nil }
        return KeelTypography.measureSingleLine(shortcutHint, font: hintFont).width + 8
    }

    private var hintFont: NSFont { KeelTypography.systemFont(ofSize: 12) }

    /// The panel keeps its `esc` while something is typed, where other fields have the cross that empties them.
    var showsCross: Bool { surfaceStyle != .panel && offersToClear && !inputField.stringValue.isEmpty }

    override public func layout() {
        super.layout()
        let valid = !bounds.isNull && bounds.width > 0 && bounds.height > 0
        let bodyFrame = valid ? bounds : .zero
        let focusFrame = valid ? bounds.insetBy(dx: -Self.focusPad, dy: -Self.focusPad) : .zero
        if let glassBody, glassBody.frame != bodyFrame { glassBody.frame = bodyFrame }
        if let focusOverlay, focusOverlay.frame != focusFrame { focusOverlay.frame = focusFrame }
        let leadPad = iconLook.textX - 2
        let trailPad: CGFloat = showsCross ? 34 : shortcutHintWidth.map { $0 + 14 } ?? 12
        // As high as a line of its text: the cell of AppKit writes at the top of a field that is higher.
        let font = KeelTypography.systemFont(ofSize: textSize)
        let textH = ceil(font.ascender - font.descender + font.leading)
        let x = leadPad
        inputField.frame = CGRect(
            x: x,
            y: (bounds.height - textH) * 0.5,
            width: max(0, bounds.width - leadPad - trailPad),
            height: textH
        )
    }

    /// The whole capsule takes the click, but for the cross that empties it.
    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if onOpenPanel != nil {
            if let glassBody {
                return glassBody.hitTest(convert(point, from: superview)) ?? self
            }
            return self
        }
        let isOnCross = showsCross
            && clearButtonRect.insetBy(dx: -3, dy: -3).contains(convert(point, from: superview))
        let isBackgroundHit = hit === self || (glassBody.map { hit.isDescendant(of: $0) } ?? false)
        return isBackgroundHit && isEnabled && !isOnCross ? inputField : hit
    }

    override public var acceptsFirstResponder: Bool {
        onOpenPanel != nil && isEnabled && window.map { KeelKeyboard.of($0).isMousePress } != true
    }

    override public func keyDown(with event: NSEvent) {
        if let onOpenPanel, [36, 49, 76].contains(event.keyCode), !isHiddenOrHasHiddenAncestor {
            if !event.isARepeat { onOpenPanel() }
        } else {
            super.keyDown(with: event)
        }
    }

    override public func accessibilityPerformPress() -> Bool {
        guard let onOpenPanel, isEnabled else { return false }
        onOpenPanel()
        return true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        if let onOpenPanel {
            onOpenPanel()
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        if showsCross && clearButtonRect.insetBy(dx: -3, dy: -3).contains(pt) {
            inputField.stringValue = ""
            onTextChanged?("")
            needsLayout = true
            needsDisplay = true
        }
    }

    public func controlTextDidBeginEditing(_ obj: Notification) {
        focusOverlay?.needsDisplay = true
        needsDisplay = true
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        focusOverlay?.needsDisplay = true
        needsDisplay = true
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
        if let onMoveInResults, let step = EmbeddedTextInputField.verticalStep(of: commandSelector) {
            return onMoveInResults(-step.direction)
        }
        return false
    }

    private var showsFocusRing: Bool {
        surfaceStyle != .panel && (window?.firstResponder === self || (inputField.currentEditor().map { window?.firstResponder === $0 } ?? false))
    }

    private func drawGlassChrome(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        if isHovered, isEnabled, !theme.isWindowInactive, surfaceStyle == .toolbar {
            KeelDrawing.fillRoundedRect(rect, radius: rect.height * 0.5, color: theme.glassGlow)
        }
        drawForegroundParts(in: rect)
    }

    private func drawGlassFocusRing(in rect: CGRect) {
        guard showsFocusRing else { return }
        guard rect.width > Self.focusPad * 2, rect.height > Self.focusPad * 2 else { return }
        let box = rect.insetBy(dx: Self.focusPad, dy: Self.focusPad)
        guard !box.isNull, box.width > 0, box.height > 0 else { return }
        KeelDrawing.drawFocusRing(box, radius: box.height * 0.5, color: theme.focusRing)
    }

    private func drawForegroundParts(in rect: CGRect) {
        drawPlaceholder()

        let look = iconLook, iconSize = look.box
        let iconX = look.x
        let iconRect = CGRect(x: iconX, y: rect.midY - iconSize * 0.5, width: iconSize, height: iconSize)
        let iconColor = theme.glassSecondaryInk
        KeelDrawing.drawSymbol(named: "magnifyingglass", in: iconRect, pointSize: iconSize * 0.85, color: iconColor)

        if showsCross {
            let clr = clearButtonRect
            KeelDrawing.fillRoundedRect(clr.insetBy(dx: 2, dy: 2), radius: 7, color: theme.controlSubtleFill)
            KeelDrawing.drawCross(in: clr, radius: 2.8, lineWidth: 1.3, color: theme.muted)
        } else if let shortcutHint, let w = shortcutHintWidth {
            let font = hintFont
            let x = rect.maxX - w - 8
            let hintRect = CGRect(x: x, y: rect.midY - 8, width: w, height: 16)
            let hintColor = theme.isWindowInactive ? theme.glassSecondaryInk : theme.glassLabel
            KeelTypography.drawSingleLine(shortcutHint, in: hintRect, font: font, color: hintColor, alignment: .center)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard !hasGlass else { return }
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = surfaceStyle == .flat ? KeelMetrics.controlRadiusSmall : rect.height * 0.5

        switch surfaceStyle {
        case .flat:
            KeelDrawing.drawField(rect, radius: radius, isEnabled: isEnabled, theme: theme)
        case .toolbar:
            KeelDrawing.drawFlatWell(rect, theme: theme, isHovered: isHovered)
        case .panel:
            break
        case .sidebar, .content:
            // On a page or a sheet the field is lighter than the other controls, on a popover it is one of them.
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: theme.isOnGlass ? theme.controlSubtleFill : theme.sidebarSearchFill)
            KeelLayerCard.drawRims(rect, radius: radius, color: theme.fieldRim)
        }
        if !isInToolbar, surfaceStyle != .flat, let edge = theme.controlEdge {
            KeelDrawing.strokeRoundedRect(rect, radius: radius, color: edge)
        }

        if showsFocusRing {
            KeelDrawing.drawFocusRing(rect, radius: radius, color: theme.focusRing)
        }

        drawForegroundParts(in: rect)
    }
}
