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
    /// The height that the line about the market last had: without a price of now it is empty and keeps its room, so nothing below moves (`A211`).
    private var nowRoom: CGFloat = 0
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
            nowRoom = 0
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
                placeView(picker, CGRect(x: x, y: top + ((Self.lineHeight - size.height) * 0.5).rounded(), width: size.width, height: size.height))
                x += size.width + Self.tokenGap
            }
        }
        var bottom = top + Self.lineHeight
        let nowHeight = nowLabel.height(forWidth: right - left)
        if nowHeight > 0 {
            placeView(nowLabel, CGRect(x: left, y: bottom + Self.nowGap, width: right - left, height: nowHeight))
            bottom += Self.nowGap + nowHeight
            nowRoom = nowHeight
        } else if nowRoom > 0 {
            bottom += Self.nowGap + nowRoom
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

    private static var font: NSFont { KeelTypography.figures(ofSize: 14, weight: .semibold) }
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
        let text = input.currentEditor()?.string ?? token?.text ?? ""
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
        case .value where text.contains(":") || text.contains("AM") || text.contains("PM") || (!suffix.isEmpty && suffix != "%" && !suffix.contains("day") && !suffix.contains("\u{5929}")):
            // Custom reminder time (`"12:59 PM"` / `"15:30"`).
            sampleWidth = ceil(KeelTypography.measureSingleLine("12:59 PM", font: Self.font).width)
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
        needsLayout = true
        superview?.needsLayout = true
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
        placeGlass()
    }

    override func layout() {
        super.layout()
        placeGlass()
    }

    /// 18 wide as in the design; the area that takes the click stays 20.
    private func placeGlass() {
        let seen = bounds.width > 2 ? bounds.insetBy(dx: 1, dy: 0) : bounds
        if glassBody.frame != seen { glassBody.frame = seen }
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
                guard let self, self.pressedHalf == target, KeelPointer.isStillHeld else { return }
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
                let glow = theme.glassPointerOverlay(isPressed: isPressedNow, isPlain: glassBody.isPlain)
                let clipRect = activeHalf == .up ? halves.up : halves.down
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).addClip()
                NSBezierPath(rect: clipRect).addClip()
                glow.setFill()
                clipRect.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }

        let dividerH = KeelMetrics.stepperDividerThickness
        let inset = KeelMetrics.stepperVerticalDividerInset
        let dividerY = halves.up.maxY - dividerH * 0.5
        theme.stepperDividerColor(isEnabled: true).setFill()
        CGRect(x: rect.minX + inset, y: dividerY, width: max(0, rect.width - inset * 2), height: dividerH).fill()

        let ink = theme.glassInk
        // Each arrow in the middle of a button 12 high beside the line between them (`aw-sb`).
        KeelDrawing.drawIcon(.chevronUp, box: 10, in: CGRect(x: rect.minX, y: halves.up.maxY - 12, width: rect.width, height: 12), color: ink)
        KeelDrawing.drawIcon(.chevronDown, box: 10, in: CGRect(x: rect.minX, y: halves.down.minY, width: rect.width, height: 12), color: ink)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Content draws on `glassBody`.
    }
}

// MARK: - Repeat

/// `Only Once`, `Once a Day` and `Every Time`, each with how often it would have sounded: one glass capsule with a grey
/// `KeelGlassLens` (3 pt inset), 13 on 16 titles (semibold when chosen) and 11 on 14 counts (regular also when chosen) (`A154`).
@MainActor
final class AlertRepeatRulesView: AlertsSurfaceView, KeelAccessibilityHitContainer {
    static let height: CGFloat = 40
    private static let lensInset: CGFloat = KeelMetrics.segmentLensInset(forCapsuleHeight: height)
    private static let dividerHeight: CGFloat = 22

    var onChoose: ((AlertRepeatRule) -> Void)?
    let bar: KeelGlassBody
    let lens: KeelGlassLens
    private let wordsView = AlertsPaintView()
    private(set) var buttons: [AlertRepeatButtonView] = []

    private var hoveredIndex: Int? { didSet { if hoveredIndex != oldValue { wordsView.needsDisplay = true } } }
    private var pressedIndex: Int? { didSet { if pressedIndex != oldValue { wordsView.needsDisplay = true } } }
    private var hasPlacedLens = false
    private var pendingSelectionGlide = false
    private var lastLaidOutWidth: CGFloat = 0
    private var trackingAreaRef: NSTrackingArea?

    override var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            syncBar()
            lens.theme = theme
            for button in buttons { button.theme = theme }
            wordsView.needsDisplay = true
        }
    }

    override init(theme: KeelTheme) {
        self.bar = KeelGlassBody(cornerRadius: nil, tint: theme.choiceGround, isInteractive: false, theme: theme)
        self.lens = KeelGlassLens(theme: theme)
        super.init(theme: theme)
        wantsLayer = true
        clipsToBounds = false
        bar.tintsPlainFill = false
        syncBar()
        lens.isHidden = true
        wordsView.wantsLayer = true
        wordsView.onDraw = { [weak self] _ in self?.drawWords() }
        addSubview(bar)
        addSubview(lens)
        addSubview(wordsView)

        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.pressedIndex = nil
            if clearHover {
                self.hoveredIndex = nil
                self.hasPlacedLens = false
            }
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        needsLayout = true
    }

    override func viewWillDraw() {
        super.viewWillDraw()
        if !hasPlacedLens, !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen,
           bounds.width > 0, !buttons.isEmpty {
            syncLens(glide: false)
            hasPlacedLens = true
        }
    }

    func show(_ items: [AlertRepeatButton], caption: String) {
        setAccessibilityLabel(caption)
        let oldSelected = buttons.firstIndex { $0.item?.isSelected == true }
        while buttons.count < items.count {
            let button = AlertRepeatButtonView(theme: theme)
            button.capsuleGlassBody = bar
            button.onPress = { [weak self] in self?.onChoose?($0) }
            buttons.append(button)
            addSubview(button)
        }
        while buttons.count > items.count {
            buttons.removeLast().removeFromSuperview()
        }
        for (button, item) in zip(buttons, items) {
            button.capsuleGlassBody = bar
            button.item = item
        }
        let newSelected = items.firstIndex { $0.isSelected }
        if oldSelected != nil, oldSelected != newSelected {
            pendingSelectionGlide = true
            syncLens(glide: true)
        }
        wordsView.needsDisplay = true
        layoutIfChanged([items.count, items.map(\.title), items.map(\.countText), newSelected])
    }

    /// Sets a programmatic hover state for 3x `GlassCamera` inspection.
    func setPreviewHover(_ rule: AlertRepeatRule?) {
        hoveredIndex = rule.flatMap { id in buttons.firstIndex { $0.item?.id == id } }
    }

    /// Sets a programmatic pressed state for 3x `GlassCamera` inspection.
    func setPreviewPress(_ rule: AlertRepeatRule?) {
        let idx = rule.flatMap { id in buttons.firstIndex { $0.item?.id == id } }
        pressedIndex = idx
        if idx != nil { hoveredIndex = idx }
    }

    private func syncBar() {
        bar.theme = theme
        bar.isUsable = true
        bar.isFlat = false
        bar.tint = theme.choiceGround
        bar.tintsPlainFill = false
        bar.plainFill = theme.plainChoiceGround
        bar.needsDisplay = true
    }

    private func segmentFrames() -> [CGRect] {
        guard !buttons.isEmpty, bounds.width > Self.lensInset * 2, bounds.height > Self.lensInset * 2 else { return [] }
        let inner = bounds.insetBy(dx: Self.lensInset, dy: Self.lensInset)
        let titleFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold)
        let countFont = KeelTypography.systemFont(ofSize: 11, weight: .regular)
        let needed = buttons.map { button -> CGFloat in
            let tW = KeelTypography.measureSingleLine(button.item?.title ?? "", font: titleFont).width
            let cW = button.item?.countText.map { KeelTypography.measureSingleLine($0, font: countFont).width } ?? 0
            return ceil(max(tW, cW)) + 16
        }
        let equalW = inner.width / CGFloat(buttons.count)
        let widths: [CGFloat]
        if needed.allSatisfy({ $0 <= equalW }) {
            widths = Array(repeating: equalW, count: buttons.count)
        } else {
            let totalNeeded = max(1, needed.reduce(0, +))
            let extra = max(0, inner.width - totalNeeded)
            let share = extra / CGFloat(buttons.count)
            let scale = min(1, inner.width / totalNeeded)
            widths = needed.map { $0 * scale + share }
        }
        var x = inner.minX
        return widths.map { w in
            let rect = CGRect(x: x, y: inner.minY, width: max(0, w), height: inner.height)
            x += w
            return rect
        }
    }

    override func layout() {
        super.layout()
        if bar.frame != bounds { bar.frame = bounds }
        if wordsView.frame != bounds { wordsView.frame = bounds }
        let widthChanged = abs(bounds.width - lastLaidOutWidth) > 0.5
        lastLaidOutWidth = bounds.width
        let shouldGlide = pendingSelectionGlide && !widthChanged
        pendingSelectionGlide = false
        let frames = segmentFrames()
        for (button, frame) in zip(buttons, frames) {
            place(button, x: frame.minX, y: 0, width: frame.width, height: bounds.height)
        }
        syncLens(glide: shouldGlide)
        wordsView.needsDisplay = true
    }

    private func syncLens(glide shouldGlide: Bool) {
        let frames = segmentFrames()
        guard bounds.width > 0, bounds.height > 0,
              let selIdx = buttons.firstIndex(where: { $0.item?.isSelected == true }),
              frames.indices.contains(selIdx) else {
            lens.isHidden = true
            return
        }
        lens.isHidden = false
        let target = frames[selIdx]
        let place = KeelDropWay.Place(middle: target.midX, width: target.width)
        let canGlide = shouldGlide && hasPlacedLens
            && !isHiddenOrHasHiddenAncestor && window != nil && !OffscreenRenderer.isRenderingOffscreen
        if canGlide {
            lens.glide(to: place, low: frames[0].minX, high: frames.last!.maxX)
            hasPlacedLens = true
        } else {
            lens.put(place, y: target.minY, height: target.height)
            if !isHiddenOrHasHiddenAncestor, window != nil, !OffscreenRenderer.isRenderingOffscreen {
                hasPlacedLens = true
            }
        }
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? { buttons }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? AlertRepeatRulesView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        for button in buttons.reversed() {
            if let win = button.window,
               win.convertToScreen(button.convert(button.bounds, to: nil)).contains(screenPoint) {
                return button
            }
        }
        return nil
    }

    // MARK: Pointer Routing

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

    private func segmentIndex(at point: CGPoint) -> Int? {
        buttons.firstIndex { $0.frame.contains(point) }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let idx = segmentIndex(at: pt)
        hoveredIndex = idx
        toolTip = idx.flatMap { buttons[$0].toolTip }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
        toolTip = nil
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = segmentIndex(at: pt) else {
            super.mouseDown(with: event)
            return
        }
        hoveredIndex = idx
        pressedIndex = idx
    }

    override func mouseDragged(with event: NSEvent) {
        guard let pressed = pressedIndex else {
            super.mouseDragged(with: event)
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        hoveredIndex = (segmentIndex(at: pt) == pressed) ? pressed : nil
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed = pressedIndex else {
            super.mouseUp(with: event)
            return
        }
        pressedIndex = nil
        let pt = convert(event.locationInWindow, from: nil)
        let idx = segmentIndex(at: pt)
        hoveredIndex = idx
        if idx == pressed, buttons.indices.contains(pressed), !isHiddenOrHasHiddenAncestor {
            buttons[pressed].press()
        }
    }

    private func drawWords() {
        let frames = segmentFrames()
        guard bounds.width > 0, bounds.height > 0, !frames.isEmpty else { return }

        // 1 pt × 22 pt dividers between adjacent unselected pieces.
        if buttons.count > 1 {
            let divY = ((bounds.height - Self.dividerHeight) * 0.5).rounded()
            for idx in 1..<min(buttons.count, frames.count) {
                let prevSelected = buttons[idx - 1].item?.isSelected == true
                let currSelected = buttons[idx].item?.isSelected == true
                if !prevSelected && !currSelected {
                    theme.glassDivider.setFill()
                    CGRect(x: frames[idx].minX - 0.5, y: divY, width: 1, height: Self.dividerHeight).fill()
                }
            }
        }

        for (idx, (button, segRect)) in zip(buttons, frames).enumerated() {
            guard let item = button.item else { continue }
            let pillRadius = segRect.height * 0.5
            let isHovered = hoveredIndex == idx
            let isPressed = pressedIndex == idx && isHovered

            if !theme.isWindowInactive {
                if isPressed {
                    KeelDrawing.fillRoundedRect(segRect, radius: pillRadius, color: theme.glassPress)
                } else if isHovered, !item.isSelected {
                    KeelDrawing.fillRoundedRect(segRect, radius: pillRadius, color: theme.glassHover)
                }
            }
            if item.isSelected, theme.increaseContrast, let edge = theme.controlEdge {
                let insetRect = segRect.insetBy(dx: 0.5, dy: 0.5)
                if !insetRect.isNull, insetRect.width > 0, insetRect.height > 0 {
                    KeelDrawing.strokeRoundedRect(insetRect, radius: max(1, pillRadius - 0.5), color: edge)
                }
            }

            let titleHeight: CGFloat = 16
            let countHeight: CGFloat = item.countText == nil ? 0 : 14
            let top = ((bounds.height - titleHeight - countHeight) * 0.5).rounded()
            let textInsetX: CGFloat = 8
            let titleFont = KeelTypography.systemFont(ofSize: 13, weight: item.isSelected ? .semibold : .regular)
            KeelTypography.drawSingleLine(
                item.title,
                in: CGRect(x: segRect.minX + textInsetX, y: top, width: max(0, segRect.width - textInsetX * 2), height: titleHeight),
                font: titleFont,
                color: theme.glassInk,
                alignment: .center
            )
            if let countText = item.countText {
                KeelTypography.drawSingleLine(
                    countText,
                    in: CGRect(x: segRect.minX + textInsetX, y: top + titleHeight, width: max(0, segRect.width - textInsetX * 2), height: countHeight),
                    font: KeelTypography.systemFont(ofSize: 11, weight: .regular),
                    color: theme.glassSecondaryInk,
                    alignment: .center
                )
            }
        }
    }
}

/// Interactive and accessible proxy for one Repeat option inside `AlertRepeatRulesView`'s single glass capsule (`A154`).
@MainActor
final class AlertRepeatButtonView: AlertsSurfaceView {
    /// The shared capsule `KeelGlassBody` carrying all three repeat choices.
    weak var capsuleGlassBody: KeelGlassBody?
    var activeGlassBody: KeelGlassBody? { capsuleGlassBody }
    var onPress: ((AlertRepeatRule) -> Void)?

    var item: AlertRepeatButton? {
        didSet {
            guard item != oldValue, let item else { return }
            setAccessibilityLabel([item.title, item.countText].compactMap(\.self).spokenList())
            setAccessibilityValue(item.isSelected ? 1 : 0)
            toolTip = "\(item.hint) (\(item.keyDigit))"
            setAccessibilityHelp(item.hint)
        }
    }

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
    }

    override func accessibilityChildren() -> [Any]? { [] }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func press() {
        if let item { onPress?(item.id) }
    }

    override func accessibilityPerformPress() -> Bool {
        press()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        // Capsule glass, lens, dividers, and text draw on `AlertRepeatRulesView`.
    }
}
