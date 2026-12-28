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
    var onFocusChanged: ((Bool) -> Void)?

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

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { onFocusChanged?(true) }
        return ok
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        if !isBegunAnew { onFocusChanged?(false) }
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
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
    /// Where the field of AppKit begins in its capsule, so text keeps 10 pt (height < 24) or 12 pt (height >= 24) of air at each end: the cell adds 2 pt of its own.
    var fieldInset: CGFloat { KeelFieldGlassView.textFieldFrameInset(forHeight: height) }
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

/// Liquid Glass text input supporting an optional visible label, inline validation error ring/message, and selected-row frosting (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
public final class KeelTextField: NSView, NSTextFieldDelegate, KeelThemeable, KeelFieldControl {
    var fieldForKeyboard: NSTextField { inputField }

    /// A field in the head of a window takes the pointer itself: pressing it, beside its letters too, never drags the window.
    override public var mouseDownCanMoveWindow: Bool { false }

    /// Shared Liquid Glass surface and focus/error ring overlay behind the editable text field.
    public let fieldGlass: KeelFieldGlassView

    public var text: String {
        get { inputField.stringValue }
        set {
            if inputField.stringValue != newValue {
                inputField.stringValue = newValue
            }
        }
    }

    public var placeholder: String {
        didSet {
            guard placeholder != oldValue else { return }
            updateFieldStyling()
            if !hasOwnAccessibilityLabel { inputField.setSpokenName(placeholder) }
        }
    }

    public var labelText: String? {
        didSet {
            guard labelText != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var errorText: String? {
        didSet {
            guard errorText != oldValue else { return }
            let hadError = oldValue?.isEmpty == false
            fieldGlass.hasError = hasError
            if hadError != hasError {
                invalidateIntrinsicContentSize()
                needsLayout = true
            }
            needsDisplay = true
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            guard controlSize != oldValue else { return }
            updateFieldStyling()
            invalidateIntrinsicContentSize()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var textAlignment: NSTextAlignment {
        didSet {
            guard textAlignment != oldValue else { return }
            updateFieldStyling()
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            inputField.apply(isEnabled: isEnabled)
            fieldGlass.isEnabled = isEnabled
            updateFieldStyling()
        }
    }

    /// `true` when this field sits on a chosen (blue) table row.
    public var isOnSelectedRow: Bool = false {
        didSet {
            guard isOnSelectedRow != oldValue else { return }
            fieldGlass.isOnSelectedRow = isOnSelectedRow
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            fieldGlass.theme = theme
            updateFieldStyling()
            needsDisplay = true
        }
    }

    /// The size of the text where it is not that of the control: 12 in the questions of the lock screen.
    public var textSize: CGFloat? {
        didSet {
            guard textSize != oldValue else { return }
            updateFieldStyling()
            needsLayout = true
        }
    }

    /// Figures typed here are in Menlo, and the placeholder stays in the system font (`TEXT-SIZES.md` §1).
    public var usesFiguresFont = false {
        didSet {
            guard usesFiguresFont != oldValue else { return }
            updateFieldStyling()
            needsLayout = true
        }
    }

    /// The weight of the text where it stands for a chosen tab (`ChartsSetTabsView`, `A153`).
    public var fontWeight: NSFont.Weight = .regular {
        didSet {
            guard fontWeight != oldValue else { return }
            updateFieldStyling()
        }
    }

    /// Where the first letter stands, for a field that takes the place of a text; `nil` for the place of its size.
    public var textStart: CGFloat? {
        didSet { if textStart != oldValue { needsLayout = true } }
    }

    /// Only the text, for a field that lies in something with a ground of its own.
    public var isBare = false {
        didSet {
            guard isBare != oldValue else { return }
            fieldGlass.isHidden = isBare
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
        self.fieldGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, isEnabled: isEnabled, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        fieldGlass.hasError = errorText?.isEmpty == false
        addSubview(fieldGlass)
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

    override public func accessibilityChildren() -> [Any]? {
        NSAccessibility.unignoredChildren(from: [inputField])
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
        inputField.onFocusChanged = { [weak self] focused in
            self?.fieldGlass.isFocused = focused
        }
        addSubview(inputField)
        updateFieldStyling()
    }

    private func updateFieldStyling() {
        let pointSize = textSize ?? controlSize.fontSize
        let placeholderFont = KeelTypography.systemFont(ofSize: pointSize, weight: .regular)
        let font = usesFiguresFont 
            ? KeelTypography.figures(ofSize: pointSize, weight: fontWeight) : KeelTypography.systemFont(ofSize: pointSize, weight: fontWeight)
        let disabledInk = theme.faint.faded(by: 0.6)
        inputField.keepsEditing {
            inputField.applyLook(
                font: font,
                color: isEnabled ? theme.glassInk : disabledInk,
                alignment: textAlignment,
                placeholder: placeholder,
                placeholderColor: isEnabled ? theme.glassSecondaryInk : disabledInk,
                placeholderFont: placeholderFont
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

    override public func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override public func layout() {
        super.layout()
        layoutParts()
    }

    private func layoutParts() {
        let box = fieldBoxRect
        let valid = !box.isNull && box.width > 0 && box.height > 0
        let glassFrame = valid ? box : .zero
        if fieldGlass.frame != glassFrame { fieldGlass.frame = glassFrame }
        // `NSTextFieldCell` adds 2 pt of its own.
        let inset = isBare ? 0 : textStart.map { $0 - 2 } ?? controlSize.fieldInset
        let textHeight = ceil((textSize ?? controlSize.fontSize) + 4)
        let nextInputFrame = CGRect(
            x: box.minX + inset,
            y: box.minY + (box.height - textHeight) * 0.5,
            width: max(0, box.width - inset * 2),
            height: textHeight
        )
        if inputField.frame != nextInputFrame { inputField.frame = nextInputFrame }
    }

    override public func mouseEntered(with event: NSEvent) {
        if isEnabled, !isBare { fieldGlass.isHovered = true }
    }

    override public func mouseExited(with event: NSEvent) {
        fieldGlass.isHovered = false
    }

    /// The whole box takes the click, not only the line of text in it.
    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        let isInBox = fieldBoxRect.contains(convert(point, from: superview))
        let isBackgroundHit = hit === self || hit.isDescendant(of: fieldGlass)
        return isBackgroundHit && isEnabled && isInBox ? inputField : hit
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        isLeavingWindow = newWindow == nil
        if newWindow == nil { fieldGlass.isFocused = false }
    }

    public func controlTextDidChange(_ obj: Notification) {
        onTextChanged?(inputField.stringValue)
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        if !inputField.isBegunAnew { fieldGlass.isFocused = false }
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
        if let errorText, !errorText.isEmpty {
            let box = fieldBoxRect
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

/// Right-aligned Liquid Glass tabular-numeral field with adjacent `−` / `+` glass stepper capsule and inline error state (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
public final class KeelNumberField: NSView, NSTextFieldDelegate, KeelThemeable, KeelFieldControl {
    var fieldForKeyboard: NSTextField { inputField }

    /// A field in the head of a window takes the pointer itself: pressing it, beside its letters too, never drags the window.
    override public var mouseDownCanMoveWindow: Bool { false }

    /// Shared Liquid Glass surface and focus/error ring overlay behind the numeric input.
    public let fieldGlass: KeelFieldGlassView

    public var value: Double? {
        didSet {
            guard value != oldValue else { return }
            syncFieldFromValue()
        }
    }

    public var decimals: Int {
        didSet {
            guard decimals != oldValue else { return }
            syncFieldFromValue()
        }
    }

    public var increment: Double
    public var minimumValue: Double?
    public var maximumValue: Double?

    public var errorText: String? {
        didSet {
            guard errorText != oldValue else { return }
            let hadError = oldValue?.isEmpty == false
            fieldGlass.hasError = hasError
            if hadError != hasError {
                invalidateIntrinsicContentSize()
                needsLayout = true
            }
            needsDisplay = true
        }
    }

    public var placeholder: String {
        didSet {
            guard placeholder != oldValue else { return }
            updateStyling()
            if !hasOwnAccessibilityLabel { inputField.setSpokenName(placeholder) }
        }
    }

    public var controlSize: KeelControlSize {
        didSet {
            guard controlSize != oldValue else { return }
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
            fieldGlass.isEnabled = isEnabled
            updateStyling()
            updateStepperGlass()
        }
    }

    /// `true` when this field sits on a chosen (blue) table row.
    public var isOnSelectedRow: Bool = false {
        didSet {
            guard isOnSelectedRow != oldValue else { return }
            fieldGlass.isOnSelectedRow = isOnSelectedRow
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            fieldGlass.theme = theme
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
        self.fieldGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, isEnabled: isEnabled, theme: theme)
        self.stepperGlass = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        fieldGlass.hasError = errorText?.isEmpty == false
        addSubview(fieldGlass)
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
        inputField.onFocusChanged = { [weak self] focused in
            self?.fieldGlass.isFocused = focused
        }
        addSubview(inputField)
        updateStyling()
    }

    private func updateStyling() {
        let font = KeelTypography.figures(ofSize: controlSize.fontSize)
        let disabledInk = theme.faint.faded(by: 0.6)
        inputField.keepsEditing {
            inputField.applyLook(
                font: font,
                color: isEnabled ? theme.glassInk : disabledInk,
                alignment: .right,
                placeholder: placeholder,
                placeholderColor: isEnabled ? theme.glassSecondaryInk : disabledInk
            )
        }
    }

    private func syncFieldFromValue() {
        let next = value.map { KeelFormat.decimal($0, decimals: decimals) } ?? ""
        if inputField.stringValue != next {
            inputField.stringValue = next
        }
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
        CGRect(x: inputBoxRect.maxX + stepperGap, y: inputBoxRect.minY, width: stepperWidth, height: inputBoxRect.height)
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
        stepperGlass.plainFill = isEnabled ? nil : theme.disabledGlassFill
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
            theme.glassPointerOverlay(isPressed: true, isPlain: stepperGlass.isPlain).setFill()
            (pressedStep < 0 ? minus : plus).fill(using: .sourceOver)
            NSGraphicsContext.restoreGraphicsState()
        }
        let dividerW = KeelMetrics.stepperDividerThickness
        let inset = KeelMetrics.stepperHorizontalDividerInset
        theme.stepperDividerColor(isEnabled: isEnabled).setFill()
        CGRect(x: floor(halfW - dividerW * 0.5), y: inset, width: dividerW, height: max(0, rect.height - inset * 2)).fill(using: .sourceOver)
        let ink = isEnabled ? theme.glassInk : theme.disabledInk
        KeelDrawing.drawIcon(.minus, box: 13, in: minus, color: ink)
        KeelDrawing.drawIcon(.plus, box: 13, in: plus, color: ink)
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
        let valid = !bounds.isNull && bounds.width > 0 && bounds.height > 0
        let glassFrame = (valid && !box.isNull && box.width > 0 && box.height > 0) ? box : .zero
        if fieldGlass.frame != glassFrame { fieldGlass.frame = glassFrame }
        let textHeight = ceil(controlSize.fontSize + 4)
        let nextInputFrame = CGRect(
            x: box.minX + controlSize.fieldInset,
            y: box.minY + (box.height - textHeight) * 0.5,
            width: max(0, box.width - controlSize.fieldInset * 2),
            height: textHeight
        )
        if inputField.frame != nextInputFrame { inputField.frame = nextInputFrame }
        let cap = stepperCapsuleRect
        let stepperFrame = valid ? cap : .zero
        if stepperGlass.frame != stepperFrame { stepperGlass.frame = stepperFrame }
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { fieldGlass.isFocused = false }
    }

    override public func mouseEntered(with event: NSEvent) {
        if isEnabled { fieldGlass.isHovered = true }
    }

    override public func mouseExited(with event: NSEvent) {
        fieldGlass.isHovered = false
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
        let isBackgroundHit = hit === self || hit.isDescendant(of: fieldGlass)
        return isBackgroundHit && isEnabled && inputBoxRect.contains(convert(point, from: superview)) ? inputField : hit
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        if !inputField.isBegunAnew { fieldGlass.isFocused = false }
        guard !inputField.isBegunAnew else { return }
        _ = commitCurrentText()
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
        if let errorText, !errorText.isEmpty {
            let box = inputBoxRect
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

/// Capsule Liquid Glass search input for the toolbar, sidebar, or content surface (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
public final class KeelSearchField: NSView, NSTextFieldDelegate, KeelThemeable, KeelFieldControl {
    var fieldForKeyboard: NSTextField { inputField }

    /// A field in the head of a window takes the pointer itself: pressing it, beside its letters too, never drags the window.
    override public var mouseDownCanMoveWindow: Bool { false }

    public enum SurfaceStyle: Sendable, Hashable {
        case content
        case toolbar
        /// The same field without a ground of its own: the first line of the panel that opens on it.
        case panel
    }

    /// Shared Liquid Glass field body (`nil` only for `.panel`, which lies on the glass of its search palette).
    public private(set) var fieldGlass: KeelFieldGlassView?

    /// Underlying `KeelGlassBody` of `fieldGlass`.
    var glassBody: KeelGlassBody? { fieldGlass?.glassBody }

    /// The smaller icon of a field that belongs to a list or a page; it stands nearer to the words, which stay where they are.
    public var hasSmallIcon = false {
        didSet { if hasSmallIcon != oldValue { needsDisplay = true } }
    }

    /// In a sheet with small controls the words are small too; the capsule keeps its height.
    public var hasSmallText = false {
        didSet {
            guard hasSmallText != oldValue else { return }
            updateStyling()
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Optional explicit font size (for example, 12 pt in 28 pt page bars and popovers).
    public var textSize: CGFloat? {
        didSet {
            guard textSize != oldValue else { return }
            updateStyling()
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Off where the field stands alone in a small popover: Esc closes that.
    public var offersToClear = true {
        didSet {
            guard offersToClear != oldValue else { return }
            lastShowsCross = showsCross
            needsLayout = true
            needsDisplay = true
        }
    }

    public var text: String {
        get { inputField.stringValue }
        set {
            guard inputField.stringValue != newValue else { return }
            let hadCross = showsCross
            let wasEmpty = inputField.stringValue.isEmpty
            inputField.stringValue = newValue
            syncTextChrome(hadCross: hadCross, wasEmpty: wasEmpty)
        }
    }

    public var placeholder: String {
        didSet {
            guard placeholder != oldValue else { return }
            updateStyling()
            if inputField.stringValue.isEmpty { needsDisplay = true }
            guard !hasOwnAccessibilityLabel else { return }
            inputField.setSpokenName(placeholder)
            if onOpenPanel != nil { super.setAccessibilityLabel(placeholder) }
        }
    }

    /// Short fallback placeholder used when narrow widths cannot fit `placeholder` (e.g. `"Search"` beside a notice capsule).
    public var compactPlaceholder: String? {
        didSet {
            guard compactPlaceholder != oldValue else { return }
            if inputField.stringValue.isEmpty { needsDisplay = true }
        }
    }

    /// Optional trailing key-cap hint shown while the field is empty (e.g. `"⌘K"` in the toolbar search field).
    public var shortcutHint: String? {
        didSet {
            guard shortcutHint != oldValue else { return }
            needsLayout = true
            needsDisplay = true
        }
    }

    public var surfaceStyle: SurfaceStyle {
        didSet {
            guard surfaceStyle != oldValue else { return }
            invalidateIntrinsicContentSize()
            syncGlassHierarchy()
            updateStyling()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            inputField.apply(isEnabled: isEnabled && onOpenPanel == nil)
            fieldGlass?.isEnabled = isEnabled
            updateStyling()
            needsDisplay = true
        }
    }

    /// `true` when this field sits on a chosen (blue) table row.
    public var isOnSelectedRow: Bool = false {
        didSet {
            guard isOnSelectedRow != oldValue else { return }
            fieldGlass?.isOnSelectedRow = isOnSelectedRow
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            fieldGlass?.theme = theme
            updateStyling()
            needsDisplay = true
        }
    }

    public var onTextChanged: ((String) -> Void)?
    public var onSubmit: ((String) -> Void)?
    public var onCancel: (() -> Void)?
    /// Fired when editing ends because focus left the field (`KeelKeyboard.wasLeft`), not on cancel or window teardown.
    public var onLeave: ((String) -> Void)?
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
            fieldGlass?.isInteractive = onOpenPanel != nil
            syncFocusState()
            updateStyling()
        }
    }

    private let inputField = EmbeddedTextInputField()
    private var hasOwnAccessibilityLabel = false
    private var isLeavingWindow = false
    private var isBeingCancelled = false
    private var lastShowsCross = false
    private var lastWasEmpty = true

    private var hasGlass: Bool { surfaceStyle != .panel }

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
        clipsToBounds = false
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
        case .content: return KeelMetrics.searchFieldSidebarHeight
        }
    }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: isInToolbar ? 440 : 180, height: fieldHeight)
    }

    private var resolvedTextSize: CGFloat {
        textSize ?? (hasSmallText ? KeelControlSize.mini.fontSize : KeelControlSize.medium.fontSize)
    }

    /// The icon in its box, and where the words begin.
    private var iconLook: (x: CGFloat, box: CGFloat, textX: CGFloat) {
        switch surfaceStyle {
        case .toolbar, .panel: (9, 17, 31.5)
        case .content: hasSmallIcon ? (13, 13, 31) : (9, 16, 31)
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
        inputField.onFocusChanged = { [weak self] _ in
            self?.syncFocusState()
        }
        addSubview(inputField)
        lastShowsCross = showsCross
        lastWasEmpty = inputField.stringValue.isEmpty
        syncGlassHierarchy()
        updateStyling()
    }

    override public var needsDisplay: Bool {
        willSet {
            guard newValue else { return }
            fieldGlass?.glassBody.needsDisplay = true
        }
    }

    override public func accessibilityChildren() -> [Any]? {
        onOpenPanel != nil ? [] : NSAccessibility.unignoredChildren(from: [inputField])
    }

    override public func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { syncFocusState() }
        return ok
    }

    override public func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        if ok { syncFocusState() }
        return ok
    }

    private func syncFocusState() {
        fieldGlass?.isFocused = showsFocusRing
    }

    private func syncGlassHierarchy() {
        if !hasGlass {
            fieldGlass?.removeFromSuperview()
            fieldGlass = nil
            return
        }
        wantsLayer = true
        if fieldGlass == nil {
            let fg = KeelFieldGlassView(
                cornerRadius: nil,
                isInteractive: onOpenPanel != nil,
                isEnabled: isEnabled,
                theme: theme
            )
            fg.isOnSelectedRow = isOnSelectedRow
            fg.onDrawContent = { [weak self] rect in self?.drawForegroundParts(in: rect) }
            addSubview(fg, positioned: .below, relativeTo: inputField)
            fieldGlass = fg
        }
        fieldGlass?.theme = theme
        fieldGlass?.isEnabled = isEnabled
        fieldGlass?.isInteractive = onOpenPanel != nil
        fieldGlass?.isOnSelectedRow = isOnSelectedRow
        syncFocusState()
    }

    override public func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        isLeavingWindow = newWindow == nil
        if newWindow == nil { fieldGlass?.isFocused = false }
    }

    /// Esc closes the popover the field stands in, also when something has been typed. Elsewhere it empties the field first.
    public var cancelsAtOnce = false

    public func clearOrCancel() {
        if !cancelsAtOnce, !inputField.stringValue.isEmpty {
            let hadCross = showsCross
            let wasEmpty = inputField.stringValue.isEmpty
            inputField.stringValue = ""
            onTextChanged?("")
            syncTextChrome(hadCross: hadCross, wasEmpty: wasEmpty)
        } else {
            isBeingCancelled = true
            Task { @MainActor [weak self] in
                self?.onCancel?()
                self?.isBeingCancelled = false
            }
        }
    }

    private func syncTextChrome(hadCross: Bool, wasEmpty: Bool) {
        let nowCross = showsCross
        let nowEmpty = inputField.stringValue.isEmpty
        lastShowsCross = nowCross
        lastWasEmpty = nowEmpty
        if hadCross != nowCross {
            layoutInputField()
        }
        if hadCross != nowCross || wasEmpty != nowEmpty {
            if hasGlass {
                fieldGlass?.glassBody.needsDisplay = true
            } else {
                needsDisplay = true
            }
        }
    }

    private func updateStyling() {
        let font = KeelTypography.systemFont(ofSize: resolvedTextSize, weight: isInToolbar ? .medium : .regular)
        let disabledInk = theme.faint.faded(by: 0.6)
        inputField.setAccessibilityPlaceholderValue(placeholder)
        inputField.keepsEditing {
            inputField.applyLook(
                font: font,
                color: isEnabled ? theme.glassInk : disabledInk,
                alignment: .left,
                placeholder: "",
                placeholderColor: isEnabled ? theme.glassSecondaryInk : disabledInk
            )
        }
    }

    /// The field draws its placeholder itself: AppKit draws the text of its fields heavier than all other text of a window, and beside
    /// the words around it the placeholder looked bold.
    private func drawPlaceholder() {
        guard inputField.stringValue.isEmpty, (inputField.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
        let drawRect = inputField.frame.insetBy(dx: 2, dy: 0)
        let font = KeelTypography.systemFont(ofSize: resolvedTextSize, weight: isInToolbar ? .medium : .regular)
        let shown: String
        if let compact = compactPlaceholder, !compact.isEmpty, drawRect.width > 0,
           !KeelTypography.fits(placeholder, font: font, width: drawRect.width) {
            shown = compact
        } else {
            shown = placeholder
        }
        KeelTypography.drawSingleLine(
            shown, in: drawRect,
            font: font,
            color: isEnabled ? theme.glassSecondaryInk : theme.disabledInk, alignment: .left
        )
    }

    override public func mouseEntered(with event: NSEvent) {
        if isEnabled { fieldGlass?.isHovered = true }
    }

    override public func mouseExited(with event: NSEvent) {
        fieldGlass?.isHovered = false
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

    private func layoutInputField() {
        let leadPad = iconLook.textX - 2
        let trailPad: CGFloat = showsCross ? 34 : shortcutHintWidth.map { $0 + 14 } ?? 12
        // As high as a line of its text: the cell of AppKit writes at the top of a field that is higher.
        let font = KeelTypography.systemFont(ofSize: resolvedTextSize)
        let textH = ceil(font.ascender - font.descender + font.leading)
        let nextFrame = CGRect(
            x: leadPad,
            y: (bounds.height - textH) * 0.5,
            width: max(0, bounds.width - leadPad - trailPad),
            height: textH
        )
        if inputField.frame != nextFrame { inputField.frame = nextFrame }
    }

    override public func layout() {
        super.layout()
        let valid = !bounds.isNull && bounds.width > 0 && bounds.height > 0
        let bodyFrame = valid ? bounds : .zero
        if let fieldGlass, fieldGlass.frame != bodyFrame { fieldGlass.frame = bodyFrame }
        layoutInputField()
    }

    /// The whole capsule takes the click, but for the cross that empties it.
    override public func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if onOpenPanel != nil {
            if let fieldGlass {
                return fieldGlass.hitTest(convert(point, from: superview)) ?? self
            }
            return self
        }
        let isOnCross = showsCross
            && clearButtonRect.insetBy(dx: -3, dy: -3).contains(convert(point, from: superview))
        let isBackgroundHit = hit === self || (fieldGlass.map { hit.isDescendant(of: $0) } ?? false)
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
            let hadCross = showsCross
            let wasEmpty = inputField.stringValue.isEmpty
            inputField.stringValue = ""
            onTextChanged?("")
            syncTextChrome(hadCross: hadCross, wasEmpty: wasEmpty)
        }
    }

    public func controlTextDidBeginEditing(_ obj: Notification) {
        syncFocusState()
    }

    public func controlTextDidEndEditing(_ obj: Notification) {
        if !inputField.isBegunAnew { syncFocusState() }
        guard !isLeavingWindow, !isBeingCancelled, !inputField.isBegunAnew, let window, KeelKeyboard.of(window).wasLeft(self) else { return }
        onLeave?(inputField.stringValue)
    }

    public func controlTextDidChange(_ obj: Notification) {
        let hadCross = lastShowsCross
        let wasEmpty = lastWasEmpty
        onTextChanged?(inputField.stringValue)
        syncTextChrome(hadCross: hadCross, wasEmpty: wasEmpty)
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

    private func drawForegroundParts(in rect: CGRect) {
        drawPlaceholder()

        let secondaryInk = isEnabled ? theme.glassSecondaryInk : theme.faint.faded(by: 0.6)
        let look = iconLook, iconSize = look.box
        let iconX = look.x
        let iconRect = CGRect(x: iconX, y: rect.midY - iconSize * 0.5, width: iconSize, height: iconSize)
        KeelDrawing.drawIcon(.search, box: iconSize, in: iconRect, color: secondaryInk)

        if showsCross {
            KeelDrawing.drawIcon(.clear, box: 18, in: clearButtonRect, color: secondaryInk, well: theme.controlSubtleFill)
        } else if let shortcutHint, let w = shortcutHintWidth {
            let font = hintFont
            let x = rect.maxX - w - 8
            let hintRect = CGRect(x: x, y: rect.midY - 8, width: w, height: 16)
            let hintColor = !isEnabled ? secondaryInk : (theme.isWindowInactive ? theme.glassSecondaryInk : theme.glassLabel)
            KeelTypography.drawSingleLine(shortcutHint, in: hintRect, font: font, color: hintColor, alignment: .center)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        guard !hasGlass else { return }
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        drawForegroundParts(in: rect)
    }
}
