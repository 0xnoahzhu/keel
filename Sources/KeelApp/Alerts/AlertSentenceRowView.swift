import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// The alert as one sentence whose numbers and words are edited in place, with the line under it that says where the market
/// stands now (`ALERTS2.md`). Words, fields and pull-downs run on and wrap like a text.
@MainActor
final class AlertSentenceRowView: AlertsSurfaceView {
    private static let padding = NSEdgeInsets(top: 10, left: 12, bottom: 9, right: 12)
    private static let lineHeight: CGFloat = 26
    private static let lineGap: CGFloat = 4
    private static let tokenGap: CGFloat = 5
    private static let nowGap: CGFloat = 3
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
    private var pickers: [AlertFieldKey: KeelPullDownButton] = [:]
    let nowLabel: AlertsTextView
    private var words: [(text: String, frame: CGRect)] = []

    private static var wordFont: NSFont { KeelTypography.systemFont(ofSize: 15, weight: .semibold) }

    override init(theme: KeelTheme) {
        nowLabel = AlertsTextView(size: 12, lineHeight: Self.nowLineHeight, ink: .muted, wraps: true, theme: theme)
        super.init(theme: theme)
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
        let field = AlertNumberTokenView(theme: theme)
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
            placeWord: { placedWords.append(($0, self.leading($1))) },
            placeView: { $0.frame = self.leading($1) }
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
                alignment: isRightToLeft ? .right : .left,
                lineBreakMode: .byClipping
            )
        }
    }
}

// MARK: - Number in the Sentence

/// A number that is typed or stepped in place, with its unit behind it.
@MainActor
final class AlertNumberTokenView: AlertsSurfaceView, NSTextFieldDelegate {
    private static let boxHeight: CGFloat = 24
    private static let stepperSize = CGSize(width: 14, height: 12)
    private static let gap: CGFloat = 2

    var onType: ((String) -> Void)?
    var onStep: ((_ direction: Int, _ tenSteps: Bool) -> Void)?
    var onFocus: (() -> Void)?
    var onEndEditing: (() -> Void)?
    var onTab: ((_ isForward: Bool) -> Void)?

    private(set) var token: AlertNumberToken?
    let input = AlertInputField()
    let upButton: AlertStepButton
    let downButton: AlertStepButton

    private static var font: NSFont { KeelTypography.systemFont(ofSize: 14, weight: .semibold) }
    private static var suffixFont: NSFont { KeelTypography.systemFont(ofSize: 15, weight: .semibold) }

    override init(theme: KeelTheme) {
        upButton = AlertStepButton(isUp: true, theme: theme)
        downButton = AlertStepButton(isUp: false, theme: theme)
        super.init(theme: theme)
        input.font = Self.font
        input.alignment = .right
        input.delegate = self
        input.onFocus = { [weak self] in
            self?.onFocus?()
            self?.needsDisplay = true
        }
        input.onAccessibilityStep = { [weak self] in self?.onStep?($0, false) }
        upButton.onPress = { [weak self] in self?.onStep?(1, $0) }
        downButton.onPress = { [weak self] in self?.onStep?(-1, $0) }
        [input, upButton, downButton].forEach(addSubview)
    }

    override var theme: KeelTheme {
        didSet {
            updateLook()
        }
    }

    private func updateLook() {
        input.applyLook(font: Self.font, color: theme.text, alignment: .right, placeholder: "", placeholderColor: theme.muted)
    }

    func show(_ next: AlertNumberToken) {
        token = next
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
        onType = nil
        onStep = nil
        onFocus = nil
        onEndEditing = nil
        onTab = nil
    }

    private var suffix: String { token?.suffix.trimmingCharacters(in: .whitespaces) ?? "" }

    private var boxWidth: CGFloat {
        max(48, (CGFloat(token?.text.count ?? 0) * 8.8 + 20).rounded())
    }

    private var suffixWidth: CGFloat {
        suffix.isEmpty ? 0 : KeelTypography.measureSingleLine(suffix, font: Self.suffixFont).width + 1
    }

    override var intrinsicContentSize: NSSize {
        let unit = suffixWidth == 0 ? 0 : Self.gap + suffixWidth
        return NSSize(width: boxWidth + Self.gap + Self.stepperSize.width + unit, height: Self.boxHeight)
    }

    private var box: CGRect {
        leading(CGRect(x: 0, y: (bounds.height - Self.boxHeight) * 0.5, width: boxWidth, height: Self.boxHeight))
    }

    override func layout() {
        super.layout()
        let box = box
        input.frame = CGRect(x: box.minX + 5, y: box.minY + 3, width: box.width - 10, height: 18)
        let stepperX = boxWidth + Self.gap
        place(upButton, x: stepperX, y: box.minY, width: Self.stepperSize.width, height: Self.stepperSize.height)
        place(downButton, x: stepperX, y: box.midY, width: Self.stepperSize.width, height: Self.stepperSize.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        KeelDrawing.fillRoundedRect(box, radius: 6, color: theme.controlSubtleFill)
        if token?.isValid == false {
            KeelDrawing.strokeRoundedRect(box, radius: 6, lineWidth: 2, color: theme.fallFill)
        } else if input.currentEditor() != nil {
            KeelDrawing.drawFocusRing(box, radius: 6, color: theme.focusRing)
        } else {
            KeelDrawing.strokeEdgeIfAsked(box, radius: 6, theme: theme)
        }
        let suffixX = boxWidth + Self.gap + Self.stepperSize.width + Self.gap
        KeelTypography.drawSingleLine(
            suffix,
            in: leading(CGRect(x: suffixX, y: 0, width: suffixWidth, height: bounds.height)),
            font: Self.suffixFont,
            color: theme.text,
            alignment: isRightToLeft ? .right : .left,
            lineBreakMode: .byClipping
        )
    }

    // MARK: Editing

    func controlTextDidChange(_ notification: Notification) {
        onType?(input.stringValue)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        onEndEditing?()
        if let token, input.stringValue != token.text {
            input.stringValue = token.text
        }
        needsDisplay = true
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
    var onFocus: (() -> Void)?
    var onAccessibilityStep: ((_ direction: Int) -> Void)?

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

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocus?() }
        return accepted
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

/// One of the two small arrows beside a number. Shift takes ten steps.
@MainActor
final class AlertStepButton: AlertsSurfaceView {
    var onPress: ((_ tenSteps: Bool) -> Void)?
    private let isUp: Bool
    private var isHovered = false { didSet { needsDisplay = true } }

    init(isUp: Bool, theme: KeelTheme) {
        self.isUp = isUp
        super.init(theme: theme)
        // VoiceOver steps the field itself.
        setAccessibilityElement(false)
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
    override func mouseDown(with event: NSEvent) { onPress?(event.modifierFlags.contains(.shift)) }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered {
            KeelDrawing.fillRoundedRect(bounds, radius: 3, color: theme.hoverOverlay)
        }
        // Smaller than the arrow of a pull-down button: two of them stand in the height of one line.
        let tip: CGFloat = isUp ? -1.4 : 1.4
        let arrow = NSBezierPath()
        arrow.move(to: CGPoint(x: bounds.midX - 2.6, y: bounds.midY - tip))
        arrow.line(to: CGPoint(x: bounds.midX, y: bounds.midY + tip))
        arrow.line(to: CGPoint(x: bounds.midX + 2.6, y: bounds.midY - tip))
        arrow.lineWidth = 0.9
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        (isHovered ? theme.text : theme.muted).setStroke()
        arrow.stroke()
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
    var onPress: ((AlertRepeatRule) -> Void)?
    private var isHovered = false { didSet { needsDisplay = true } }

    var item: AlertRepeatButton? {
        didSet {
            guard item != oldValue, let item else { return }
            setAccessibilityLabel([item.title, item.countText].compactMap(\.self).joined(separator: ", "))
            setAccessibilityValue(item.isSelected ? 1 : 0)
            toolTip = "\(item.hint) (\(item.keyDigit))"
            setAccessibilityHelp(item.hint)
            needsDisplay = true
        }
    }

    override init(theme: KeelTheme) {
        super.init(theme: theme)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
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
    override func mouseDown(with event: NSEvent) { press() }

    override func draw(_ dirtyRect: NSRect) {
        guard let item else { return }
        KeelDrawing.fillRoundedRect(bounds, radius: 8, color: item.isSelected ? theme.tint : theme.controlFill)
        if isHovered {
            KeelDrawing.fillRoundedRect(bounds, radius: 8, color: theme.hoverOverlay)
        }
        KeelDrawing.strokeEdgeIfAsked(bounds, radius: 8, theme: theme)
        let ink = item.isSelected ? theme.onTint : theme.text
        let titleHeight: CGFloat = 17
        let countHeight: CGFloat = item.countText == nil ? 0 : 14
        let top = ((bounds.height - titleHeight - countHeight) * 0.5).rounded()
        KeelTypography.drawSingleLine(
            item.title,
            in: CGRect(x: 6, y: top, width: bounds.width - 12, height: titleHeight),
            font: KeelTypography.systemFont(ofSize: 13, weight: .semibold),
            color: ink,
            alignment: .center
        )
        if let countText = item.countText {
            KeelTypography.drawSingleLine(
                countText,
                in: CGRect(x: 6, y: top + titleHeight, width: bounds.width - 12, height: countHeight),
                font: KeelTypography.systemFont(ofSize: 11),
                color: ink.withAlphaComponent(0.8),
                alignment: .center
            )
        }
    }
}
