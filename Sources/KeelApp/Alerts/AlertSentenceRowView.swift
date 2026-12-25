import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The alert as one sentence whose numbers and words are edited in place, with the line under it that says where the market
/// stands now (`ALERTS2.md`). Words, fields and pull-downs run on and wrap like a text.
@MainActor
final class AlertSentenceRowView: AlertsSurfaceView {
    private static let padding = NSEdgeInsets(top: 10, left: 12, bottom: 9, right: 12)
    private static var lineHeight: CGFloat { max(26, KeelMetrics.controlHeightMedium + 2) }
    private static let lineGap: CGFloat = 6
    private static let tokenGap: CGFloat = 6
    private static let nowGap: CGFloat = 6
    private static let nowLineHeight: CGFloat = 16

    var onType: ((String, AlertFieldKey) -> Void)?
    var onEndEditing: ((AlertFieldKey) -> Void)?
    var onStep: ((AlertFieldKey, _ direction: Int, _ tenSteps: Bool) -> Void)?
    /// The field that has the keyboard, or `nil` once none has.
    var onFocusChanged: ((AlertFieldKey?) -> Void)?
    var onOpenPicker: ((AlertPickerToken, NSView) -> Void)?
    /// Tab in the last field and Shift-Tab in the first one.
    var onLeave: ((_ isForward: Bool) -> Void)?

    private(set) var parts: [AlertSentencePart] = []
    /// The sentence that is shown: another one gets fields of its own.
    private var sentenceId: [String] = []
    private var fields: [AlertFieldKey: AlertNumberTokenView] = [:]
    /// Reuses token views (and their `KeelFieldGlassView` + stepper glass bodies) when switching alert kinds.
    private var pooledFields: [AlertNumberTokenView] = []
    private var pickers: [AlertFieldKey: KeelPullDownButton] = [:]
    let nowLabel: AlertsTextView
    private var words: [(text: String, frame: CGRect)] = []

    private static var wordFont: NSFont { KeelTypography.systemFont(ofSize: 15, weight: .semibold) }

    override init(theme: KeelTheme) {
        nowLabel = AlertsTextView(size: 12, lineHeight: Self.nowLineHeight, ink: .muted, wraps: true, theme: theme)
        super.init(theme: theme)
        wantsLayer = true
        clipsToBounds = false
        addSubview(nowLabel)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    /// - Parameter invalidText: what a wrong number has to be; it stands in the place of the line about the market.
    func show(_ next: [AlertSentencePart], id: [String], nowText: String, invalidText: String?, spokenText: String) {
        setAccessibilityLabel(spokenText)
        if id != sentenceId {
            forgetFields()
            sentenceId = id
        }
        nowLabel.ink = invalidText == nil ? .muted : .danger
        let nowText = invalidText ?? nowText
        guard next != parts || nowText != nowLabel.text else { return }
        parts = next
        nowLabel.text = nowText

        var shownFields: Set<AlertFieldKey> = []
        var shownPickers: Set<AlertFieldKey> = []
        for part in next {
            switch part {
            case .text:
                continue
            case .number(let token):
                shownFields.insert(token.id)
                fieldView(for: token.id).show(token)
            case .picker(let token):
                shownPickers.insert(token.id)
                let picker = pickerView(for: token.id)
                picker.title = token.selectedTitle
                picker.setAccessibilityLabel(token.selectedTitle)
                picker.onPress = { [weak self, weak picker] _ in
                    guard let self, let picker else { return }
                    self.onOpenPicker?(token, picker)
                }
            }
        }
        for (key, field) in fields where !shownFields.contains(key) {
            field.disconnect()
            field.removeFromSuperview()
            pooledFields.append(field)
            fields[key] = nil
        }
        for (key, picker) in pickers where !shownPickers.contains(key) {
            picker.removeFromSuperview()
            pickers[key] = nil
        }
        needsLayout = true
        needsDisplay = true
    }

    /// Starts anew for another sentence or another window: a field being edited belongs to the one before.
    func forgetFields() {
        for field in fields.values {
            field.disconnect()
            field.removeFromSuperview()
            pooledFields.append(field)
        }
        fields = [:]
        pickers.values.forEach { $0.removeFromSuperview() }
        pickers = [:]
        parts = []
    }

    func fieldToken(_ key: AlertFieldKey) -> AlertNumberTokenView? { fields[key] }
    func picker(_ key: AlertFieldKey) -> KeelPullDownButton? { pickers[key] }

    @discardableResult
    func focus(_ key: AlertFieldKey) -> Bool {
        fields[key]?.focus() ?? false
    }

    private func fieldView(for key: AlertFieldKey) -> AlertNumberTokenView {
        if let known = fields[key] { return known }
        let field: AlertNumberTokenView
        if let reused = pooledFields.popLast() {
            reused.reattach(theme: theme)
            field = reused
        } else {
            field = AlertNumberTokenView(theme: theme)
        }
        field.onType = { [weak self] in self?.onType?($0, key) }
        field.onStep = { [weak self] direction, tenSteps in self?.onStep?(key, direction, tenSteps) }
        field.onFocus = { [weak self] in
            self?.onFocusChanged?(key)
            // The line under the sentence says what is wrong with the value: in a small window it comes into view with the field.
            self.map { _ = $0.scrollToVisible($0.bounds) }
        }
        field.onEndEditing = { [weak self] in
            self?.onEndEditing?(key)
            self?.onFocusChanged?(nil)
        }
        field.onTab = { [weak self] isForward in self?.moveFocus(from: key, isForward: isForward) }
        fields[key] = field
        addSubview(field)
        return field
    }

    private func pickerView(for key: AlertFieldKey) -> KeelPullDownButton {
        if let known = pickers[key] { return known }
        let picker = KeelPullDownButton(title: "", theme: theme)
        (picker.titleSize, picker.titleWeight) = (14, .semibold)
        pickers[key] = picker
        addSubview(picker)
        return picker
    }

    private func moveFocus(from key: AlertFieldKey, isForward: Bool) {
        let stops = stops
        guard let index = stops.firstIndex(where: { $0 === fields[key] }) else { return }
        let next = index + (isForward ? 1 : -1)
        if stops.indices.contains(next) {
            focus(stops[next])
        } else {
            onLeave?(isForward)
        }
    }

    /// The numbers and the choices of the sentence in the order in which they are read.
    private var stops: [NSView] {
        parts.compactMap { part in
            switch part {
            case .text: return nil
            case .number(let token): return fields[token.id]
            case .picker(let token): return pickers[token.id]
            }
        }
    }

    @discardableResult
    private func focus(_ stop: NSView) -> Bool {
        (stop as? AlertNumberTokenView)?.focus() ?? giveKeys(to: stop)
    }

    /// Tab from the window itself goes to the first number, or to the first choice of a sentence without numbers.
    @discardableResult
    func focusFirst() -> Bool {
        let stops = stops
        return (stops.first { $0 is AlertNumberTokenView } ?? stops.first).map(focus) ?? false
    }

    // MARK: Layout

    func height(forWidth width: CGFloat) -> CGFloat {
        arrange(width: width, placeWord: { _, _ in }, placeView: { _, _ in })
    }

    override func layout() {
        super.layout()
        var placedWords: [(String, CGRect)] = []
        _ = arrange(
            width: bounds.width,
            placeWord: { placedWords.append(($0, $1)) },
            placeView: { $0.frame = $1 }
        )
        words = placedWords
        needsDisplay = true
    }

    private func arrange(
        width: CGFloat,
        placeWord: (String, CGRect) -> Void,
        placeView: (NSView, CGRect) -> Void
    ) -> CGFloat {
        let left = Self.padding.left
        let right = width - Self.padding.right
        let font = Self.wordFont
        let space = KeelTypography.measureSingleLine(" ", font: font).width
        var x = left
        var top = Self.padding.top

        func advance(to itemWidth: CGFloat) {
            if x > left, x + itemWidth > right {
                x = left
                top += Self.lineHeight + Self.lineGap
            }
        }
        for part in parts {
            switch part {
            case .text(let text):
                for word in text.split(separator: " ").map(String.init) {
                    let wordWidth = KeelTypography.measureSingleLine(word, font: font).width + 1
                    advance(to: wordWidth)
                    placeWord(word, CGRect(x: x, y: top, width: wordWidth, height: Self.lineHeight))
                    x += wordWidth + space - 1
                }
                x += Self.tokenGap - space + 1
            case .number(let token):
                guard let field = fields[token.id] else { continue }
                let size = field.intrinsicContentSize
                advance(to: size.width)
                placeView(field, CGRect(x: x, y: top, width: size.width, height: Self.lineHeight))
                x += size.width + Self.tokenGap
            case .picker(let token):
                guard let picker = pickers[token.id] else { continue }
                let size = picker.intrinsicContentSize
                advance(to: size.width)
                placeView(picker, CGRect(x: x, y: top + 1, width: size.width, height: size.height))
                x += size.width + Self.tokenGap
            }
        }
        var bottom = top + Self.lineHeight
        let nowHeight = nowLabel.height(forWidth: right - left)
        if nowHeight > 0 {
            placeView(nowLabel, CGRect(x: left, y: bottom + Self.nowGap, width: right - left, height: nowHeight))
            bottom += Self.nowGap + nowHeight
        }
        return bottom + Self.padding.bottom
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(bounds, radius: 6, color: theme.sunk)
        KeelDrawing.strokeEdgeIfAsked(bounds, radius: 6, theme: theme)
        for word in words {
            KeelTypography.drawSingleLine(
                word.text,
                in: word.frame,
                font: Self.wordFont,
                color: theme.text,
                alignment: .left,
                lineBreakMode: .byClipping
            )
        }
    }
}

// MARK: - Number in the Sentence

/// A number that is typed or stepped in place, with its unit behind it.
@MainActor
final class AlertNumberTokenView: AlertsSurfaceView, NSTextFieldDelegate {
    private static var boxHeight: CGFloat { KeelMetrics.controlHeightMedium }
    private static let gap: CGFloat = 6

    var onType: ((String) -> Void)?
    var onStep: ((_ direction: Int, _ tenSteps: Bool) -> Void)?
    var onFocus: (() -> Void)?
    var onEndEditing: (() -> Void)?
    var onTab: ((_ isForward: Bool) -> Void)?

    private(set) var token: AlertNumberToken?
    let fieldGlass: KeelFieldGlassView
    let input = AlertInputField()
    let stepper: AlertNumberStepper

    private static var font: NSFont { KeelTypography.systemFont(ofSize: 14, weight: .semibold) }
    private static var suffixFont: NSFont { KeelTypography.systemFont(ofSize: 15, weight: .semibold) }

    override var mouseDownCanMoveWindow: Bool { false }

    override init(theme: KeelTheme) {
        fieldGlass = KeelFieldGlassView(cornerRadius: nil, isInteractive: false, isEnabled: true, theme: theme)
        stepper = AlertNumberStepper(theme: theme)
        super.init(theme: theme)
        wantsLayer = true
        clipsToBounds = false
        input.font = Self.font
        input.alignment = .right
        wireInput()
        input.onAccessibilityStep = { [weak self] in self?.onStep?($0, false) }
        stepper.onStep = { [weak self] direction, tenSteps in
            self?.onStep?(direction, tenSteps)
        }
        [fieldGlass, input, stepper].forEach(addSubview)
        updateLook()
    }

    private func wireInput() {
        input.delegate = self
        input.onFocusChanged = { [weak self] focused in
            guard let self else { return }
            self.fieldGlass.isFocused = focused
            if focused { self.onFocus?() }
        }
    }

    func reattach(theme nextTheme: KeelTheme) {
        self.theme = nextTheme
        token = nil
        fieldGlass.isFocused = false
        fieldGlass.hasError = false
        wireInput()
    }

    override var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            fieldGlass.theme = theme
            stepper.theme = theme
            updateLook()
        }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { fieldGlass.isFocused = false }
    }

    private func updateLook() {
        input.keepsEditing {
            input.applyLook(font: Self.font, color: theme.glassInk, alignment: .right, placeholder: "", placeholderColor: theme.glassSecondaryInk)
        }
    }

    func show(_ next: AlertNumberToken) {
        token = next
        fieldGlass.hasError = !next.isValid
        updateLook()
        input.toolTip = next.tooltip
        input.setSpokenName(next.text + next.suffix)
        input.setAccessibilityHelp(next.tooltip)
        // What is being typed is already in the field; only a stepped or rewritten number goes in.
        if let editor = input.currentEditor() {
            if editor.string != next.text {
                editor.string = next.text
                editor.selectAll(nil)
            }
        } else if input.stringValue != next.text {
            input.stringValue = next.text
        }
        needsLayout = true
        needsDisplay = true
    }

    @discardableResult
    func focus() -> Bool {
        giveKeys(to: input)
    }

    /// The field goes away; what its editor still says on leaving concerns nobody.
    func disconnect() {
        stepper.stopRepeat()
        fieldGlass.isFocused = false
        fieldGlass.hasError = false
        input.delegate = nil
        input.onFocusChanged = nil
        onType = nil
        onStep = nil
        onFocus = nil
        onEndEditing = nil
        onTab = nil
    }

    private var suffix: String { token?.suffix.trimmingCharacters(in: .whitespaces) ?? "" }

    private var boxWidth: CGFloat {
        let text = token?.text ?? ""
        let inset = KeelFieldGlassView.textInset(forHeight: effectiveBoxHeight)
        let measured = ceil(KeelTypography.measureSingleLine(text, font: Self.font).width)
        let sampleWidth: CGFloat
        switch token?.id {
        case .low, .high:
            // Price range bounds fit five figures with two decimals ("12,345.67") cleanly inside capsule ends.
            sampleWidth = ceil(KeelTypography.measureSingleLine("12,345.67", font: Self.font).width)
        case .value where suffix.isEmpty:
            // Price levels fit five figures with two decimals ("12,345.67") cleanly inside capsule ends.
            sampleWidth = ceil(KeelTypography.measureSingleLine("12,345.67", font: Self.font).width)
        default:
            sampleWidth = 44
        }
        return max(60, max(measured, sampleWidth) + inset * 2 + 2)
    }

    private var suffixWidth: CGFloat {
        suffix.isEmpty ? 0 : KeelTypography.measureSingleLine(suffix, font: Self.suffixFont).width + 1
    }

    private var inputHeight: CGFloat {
        max(18, ceil(KeelTypography.measureSingleLine("0", font: Self.font).height))
    }

    private var effectiveBoxHeight: CGFloat {
        max(Self.boxHeight, inputHeight + 6)
    }

    private var stepperSize: CGSize {
        CGSize(width: AlertNumberStepper.width, height: effectiveBoxHeight)
    }

    override var intrinsicContentSize: NSSize {
        let unit = suffixWidth == 0 ? 0 : Self.gap + suffixWidth
        return NSSize(width: boxWidth + Self.gap + stepperSize.width + unit, height: effectiveBoxHeight)
    }

    private var box: CGRect {
        CGRect(x: 0, y: (bounds.height - effectiveBoxHeight) * 0.5, width: boxWidth, height: effectiveBoxHeight)
    }

    override func accessibilityChildren() -> [Any]? { [input] }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        let local = convert(point, from: superview)
        let isBackgroundHit = hit === self || hit.isDescendant(of: fieldGlass)
        return isBackgroundHit && box.contains(local) ? input : hit
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard newSize != frame.size else { return }
        super.setFrameSize(newSize)
        layoutParts()
    }

    override func layout() {
        super.layout()
        layoutParts()
    }

    private func layoutParts() {
        let box = box
        if fieldGlass.frame != box { fieldGlass.frame = box }
        let ih = inputHeight
        let frameInset = KeelFieldGlassView.textFieldFrameInset(forHeight: box.height)
        let nextInputFrame = CGRect(
            x: box.minX + frameInset,
            y: box.minY + ((box.height - ih) * 0.5).rounded(),
            width: max(0, box.width - frameInset * 2),
            height: ih
        )
        if input.frame != nextInputFrame { input.frame = nextInputFrame }
        let stepSize = stepperSize
        let stepperX = boxWidth + Self.gap
        let stepperY = box.minY + ((effectiveBoxHeight - stepSize.height) * 0.5).rounded()
        place(stepper, x: stepperX, y: stepperY, width: stepSize.width, height: stepSize.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !suffix.isEmpty else { return }
        let suffixX = boxWidth + Self.gap + stepperSize.width + Self.gap
        KeelTypography.drawSingleLine(
            suffix,
            in: CGRect(x: suffixX, y: 0, width: suffixWidth, height: bounds.height),
            font: Self.suffixFont,
            color: theme.text,
            alignment: .left,
            lineBreakMode: .byClipping
        )
    }

    // MARK: Editing

    func controlTextDidChange(_ notification: Notification) {
        onType?(input.stringValue)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard !input.isBegunAnew else { return }
        fieldGlass.isFocused = false
        onEndEditing?()
        if let token, input.stringValue != token.text {
            input.stringValue = token.text
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        switch command {
        case #selector(NSResponder.insertTab(_:)):
            onTab?(true)
        case #selector(NSResponder.insertBacktab(_:)):
            onTab?(false)
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)),
             #selector(NSResponder.moveUpAndModifySelection(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)),
             #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:)):
            // Up, Down, Return and Escape are the window's: `AlertWindowSheetController.handleKey` has them.
            passKeyOn()
        default:
            return false
        }
        return true
    }
}

/// A text field without a frame of its own that says when it gets the keyboard.
@MainActor
final class AlertInputField: NSTextField {
    var onFocusChanged: ((Bool) -> Void)?
    var onAccessibilityStep: ((_ direction: Int) -> Void)?
    private(set) var isBegunAnew = false

    override var mouseDownCanMoveWindow: Bool { false }

    init() {
        super.init(frame: .zero)
        isBordered = false
        drawsBackground = false
        focusRingType = .none
        usesSingleLineMode = true
        lineBreakMode = .byClipping
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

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
        guard newSize != frame.size else { return }
        keepsEditing { super.setFrameSize(newSize) }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChanged?(true) }
        return accepted
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        if !isBegunAnew { onFocusChanged?(false) }
    }

    override func accessibilityPerformIncrement() -> Bool {
        onAccessibilityStep?(1)
        return onAccessibilityStep != nil
    }

    override func accessibilityPerformDecrement() -> Bool {
        onAccessibilityStep?(-1)
        return onAccessibilityStep != nil
    }
}

/// Vertical glass capsule with up and down arrows and a hairline between them (`A143`); VoiceOver steps the field itself.
@MainActor
final class AlertNumberStepper: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    static let width: CGFloat = 20

    enum Half: Equatable {
        case up
        case down

        var direction: Int { self == .up ? 1 : -1 }
    }

    let glassBody: KeelGlassBody
    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            glassBody.theme = theme
            glassBody.needsDisplay = true
        }
    }

    var onStep: ((_ direction: Int, _ tenSteps: Bool) -> Void)?

    private var hoveredHalf: Half? {
        didSet { if hoveredHalf != oldValue { glassBody.needsDisplay = true } }
    }
    private var pressedHalf: Half? {
        didSet { if pressedHalf != oldValue { glassBody.needsDisplay = true } }
    }
    private var pressedShift = false
    private var repeatTask: Task<Void, Never>?
    private var trackingAreaRef: NSTrackingArea?

    init(theme: KeelTheme) {
        self.theme = theme
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        glassBody.onDraw = { [weak self] rect in self?.drawContent(in: rect) }
        addSubview(glassBody)
        setAccessibilityElement(false)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.stopRepeat()
            self.pressedHalf = nil
            if clearHover { self.hoveredHalf = nil }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? { [] }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        (superview as? AlertNumberTokenView)?.input
    }

    func step(_ direction: Int, tenSteps: Bool = false) {
        onStep?(direction, tenSteps)
    }

    func stopRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopRepeat()
            pressedHalf = nil
        }
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if glassBody.frame != bounds { glassBody.frame = bounds }
    }

    override func layout() {
        super.layout()
        if glassBody.frame != bounds { glassBody.frame = bounds }
    }

    private func halfRects(in rect: CGRect) -> (up: CGRect, down: CGRect) {
        let mid = (rect.height * 0.5).rounded()
        return (
            CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: mid),
            CGRect(x: rect.minX, y: rect.minY + mid, width: rect.width, height: max(0, rect.height - mid))
        )
    }

    private func half(at point: CGPoint) -> Half? {
        guard bounds.contains(point) else { return nil }
        return point.y < (bounds.height * 0.5).rounded() ? .up : .down
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseMoved(with event: NSEvent) {
        hoveredHalf = half(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        hoveredHalf = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let target = half(at: convert(event.locationInWindow, from: nil)) else { return }
        hoveredHalf = target
        pressedHalf = target
        pressedShift = event.modifierFlags.contains(.shift)
        onStep?(target.direction, pressedShift)
        startRepeat(for: target)
    }

    override func mouseDragged(with event: NSEvent) {
        guard pressedHalf != nil else { return }
        let current = half(at: convert(event.locationInWindow, from: nil))
        hoveredHalf = (current == pressedHalf) ? current : nil
    }

    override func mouseUp(with event: NSEvent) {
        stopRepeat()
        pressedHalf = nil
        hoveredHalf = half(at: convert(event.locationInWindow, from: nil))
    }

    private func startRepeat(for target: Half) {
        stopRepeat()
        repeatTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            while !Task.isCancelled {
                guard let self, self.pressedHalf == target else { return }
                if self.hoveredHalf == target, !self.isHiddenOrHasHiddenAncestor, self.window != nil {
                    let tenSteps = self.pressedShift || NSEvent.modifierFlags.contains(.shift)
                    self.onStep?(target.direction, tenSteps)
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func drawContent(in rect: CGRect) {
        guard rect.width > 0, rect.height > 0 else { return }
        let radius = min(rect.width, rect.height) * 0.5
        let halves = halfRects(in: rect)

        if !theme.isWindowInactive {
            let activeHalf = pressedHalf ?? hoveredHalf
            if let activeHalf, (pressedHalf == nil || hoveredHalf == activeHalf) {
                let isPressedNow = pressedHalf == activeHalf && hoveredHalf == activeHalf
                let glow = (isPressedNow && glassBody.isPlain) ? theme.glassPress : theme.glassGlow
                let clipRect = activeHalf == .up ? halves.up : halves.down
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
                NSBezierPath(rect: clipRect).addClip()
                glow.setFill()
                clipRect.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        let dividerY = halves.up.maxY - 0.5
        theme.glassDivider.setFill()
        CGRect(x: rect.minX + 3, y: dividerY, width: max(0, rect.width - 6), height: 1).fill()

        let ink = theme.glassInk
        KeelDrawing.drawChevron(direction: .up, in: halves.up.insetBy(dx: 3, dy: 1), lineWidth: 1.35, color: ink)
        KeelDrawing.drawChevron(direction: .down, in: halves.down.insetBy(dx: 3, dy: 1), lineWidth: 1.35, color: ink)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Content draws on `glassBody`.
    }
}

// MARK: - Repeat

/// `Only Once`, `Once a Day` and `Every Time`, each with how often it would have sounded.
@MainActor
final class AlertRepeatRulesView: AlertsSurfaceView {
    static let height: CGFloat = 40
    private static let gap: CGFloat = 6

    var onChoose: ((AlertRepeatRule) -> Void)?
    private(set) var buttons: [AlertRepeatButtonView] = []

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }

    func show(_ items: [AlertRepeatButton], caption: String) {
        setAccessibilityLabel(caption)
        while buttons.count < items.count {
            let button = AlertRepeatButtonView(theme: theme)
            button.onPress = { [weak self] in self?.onChoose?($0) }
            buttons.append(button)
            addSubview(button)
        }
        for (button, item) in zip(buttons, items) {
            button.item = item
        }
        layoutIfChanged([items.count])
    }

    override func layout() {
        super.layout()
        guard !buttons.isEmpty else { return }
        let width = (bounds.width - Self.gap * CGFloat(buttons.count - 1)) / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            place(button, x: (width + Self.gap) * CGFloat(index), y: 0, width: width, height: Self.height)
        }
    }
}

@MainActor
final class AlertRepeatButtonView: AlertsSurfaceView {
    let glassBody: KeelGlassBody
    var onPress: ((AlertRepeatRule) -> Void)?
    private var isHovered = false { didSet { if isHovered != oldValue { glassBody.needsDisplay = true } } }
    private var isPressed = false { didSet { if isPressed != oldValue { glassBody.needsDisplay = true } } }

    var item: AlertRepeatButton? {
        didSet {
            guard item != oldValue, let item else { return }
            setAccessibilityLabel([item.title, item.countText].compactMap(\.self).spokenList())
            setAccessibilityValue(item.isSelected ? 1 : 0)
            toolTip = "\(item.hint) (\(item.keyDigit))"
            setAccessibilityHelp(item.hint)
            syncGlassBody()
        }
    }

    override var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncGlassBody()
        }
    }

    override init(theme: KeelTheme) {
        self.glassBody = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
        super.init(theme: theme)
        wantsLayer = true
        clipsToBounds = false
        glassBody.onDraw = { [weak self] rect in self?.drawContent(in: rect) }
        addSubview(glassBody)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.isPressed = false
            if clearHover { self.isHovered = false }
        }
        syncGlassBody()
    }

    override func accessibilityChildren() -> [Any]? { [] }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        if glassBody.frame != bounds { glassBody.frame = bounds }
    }

    override func layout() {
        super.layout()
        if glassBody.frame != bounds { glassBody.frame = bounds }
    }

    func press() {
        if let item { onPress?(item.id) }
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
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
            press()
        }
    }

    private func syncGlassBody() {
        let selected = item?.isSelected ?? false
        glassBody.theme = theme
        glassBody.isUsable = true
        if selected {
            glassBody.isFlat = theme.isWindowInactive
            glassBody.tint = theme.isWindowInactive ? nil : theme.tint
            glassBody.plainFill = theme.isWindowInactive ? theme.tint : nil
        } else {
            glassBody.isFlat = false
            glassBody.tint = nil
            glassBody.plainFill = nil
        }
        glassBody.needsDisplay = true
    }

    private func drawContent(in rect: CGRect) {
        guard let item, rect.width > 0, rect.height > 0 else { return }
        let radius = rect.height * 0.5
        if !theme.isWindowInactive, isHovered || isPressed {
            let glow: NSColor
            if item.isSelected {
                glow = (isPressed && isHovered) ? theme.glassPressOnTint : theme.glassGlowOnTint
            } else {
                glow = (isPressed && isHovered && glassBody.isPlain) ? theme.glassPress : theme.glassGlow
            }
            KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
        }
        let titleInk = item.isSelected ? theme.onTint : theme.glassInk
        let countInk = item.isSelected
            ? (theme.isWindowInactive ? theme.onTint : theme.onTint.withAlphaComponent(0.92))
            : theme.glassSecondaryInk
        let titleHeight: CGFloat = 17
        let countHeight: CGFloat = item.countText == nil ? 0 : 14
        let top = ((rect.height - titleHeight - countHeight) * 0.5).rounded()
        let textInsetX: CGFloat = 14
        KeelTypography.drawSingleLine(
            item.title,
            in: CGRect(x: textInsetX, y: top, width: max(0, rect.width - textInsetX * 2), height: titleHeight),
            font: KeelTypography.systemFont(ofSize: 13, weight: .semibold),
            color: titleInk,
            alignment: .center
        )
        if let countText = item.countText {
            KeelTypography.drawSingleLine(
                countText,
                in: CGRect(x: textInsetX, y: top + titleHeight, width: max(0, rect.width - textInsetX * 2), height: countHeight),
                font: KeelTypography.systemFont(ofSize: 11),
                color: countInk,
                alignment: .center
            )
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Content draws on `glassBody`.
    }
}
