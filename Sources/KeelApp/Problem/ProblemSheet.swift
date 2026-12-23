import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// `Help › Note a Problem…`: one sentence for the log, with a picture of the windows and the last minutes complete.
@MainActor
final class ProblemSheet: KeelFlippedView, KeelThemeable {
    static let cardWidth: CGFloat = 460

    var theme: KeelTheme {
        didSet {
            overlay.theme = theme
            body.theme = theme
        }
    }

    let body: ProblemSheetView
    private let store: KeelStore
    private let desk: ProblemDesk
    private let overlay: KeelSheetOverlayView

    init(store: KeelStore, desk: ProblemDesk, theme: KeelTheme) {
        self.store = store
        self.desk = desk
        self.theme = theme
        body = ProblemSheetView(localizer: store.localizer, theme: theme)
        overlay = KeelSheetOverlayView(
            cardSize: CGSize(width: Self.cardWidth, height: body.height(forWidth: Self.cardWidth)), contentView: body, theme: theme
        )
        super.init(frame: .zero)
        addSubview(overlay)
        body.textView.string = desk.text
        body.pictureSwitch.isOn = desk.hasPictures
        overlay.onCancel = { [weak self] in self?.close() }
        body.cancelButton.onAction = { [weak self] in self?.close() }
        body.saveButton.onAction = { [weak self] in self?.save(exports: false) }
        body.exportButton.onAction = { [weak self] in self?.save(exports: true) }
        // What was typed is kept when the lock comes over the sheet.
        body.onChange = { [weak self] in
            guard let self else { return }
            self.desk.text = self.body.textView.string
            self.desk.hasPictures = self.body.pictureSwitch.isOn
        }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func reload() {
        body.show(store.localizer)
        overlay.setAccessibilityLabel(store.localizer.string("problem.title"))
        overlay.cardSize = CGSize(width: Self.cardWidth, height: body.height(forWidth: Self.cardWidth))
    }

    override func layout() {
        super.layout()
        overlay.frame = bounds
    }

    private func close() {
        guard !body.isWorking else { return }
        store.closeSheet(ProblemDesk.sheetId)
    }

    private func save(exports: Bool) {
        guard !body.isWorking else { return }
        body.isWorking = true
        Task { @MainActor [store, desk, body] in
            let isNoted = await desk.note()
            let file = isNoted && exports ? await desk.export() : nil
            body.isWorking = false
            guard isNoted, file != nil || !exports else {
                let problem = isNoted ? "problem.notExported" : "problem.notNoted"
                body.problem = problem
                reload()
                if let window {
                    NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
                        .announcement: store.localizer.string(problem), .priority: NSAccessibilityPriorityLevel.high.rawValue
                    ])
                }
                return
            }
            store.closeSheet(ProblemDesk.sheetId)
            store.tellThatProblemIsNoted(exportedTo: file)
        }
    }
}

@MainActor
final class ProblemSheetView: KeelFlippedView {
    var theme: KeelTheme {
        didSet {
            for button in [exportButton, cancelButton, saveButton] { button.theme = theme }
            pictureSwitch.theme = theme
            colorText()
            needsDisplay = true
        }
    }

    var onChange: (() -> Void)?
    /// The key of the text that says what went wrong.
    var problem: String?
    var isWorking = false {
        didSet { for button in [exportButton, cancelButton, saveButton] { button.isEnabled = !isWorking } }
    }

    let textView = ProblemTextView.make()
    let pictureSwitch: KeelSwitch
    let exportButton: KeelButton
    let cancelButton: KeelButton
    let saveButton: KeelButton
    private let scrollView = NSScrollView()
    private var localizer: Localizer

    private static let edge: CGFloat = 20
    private static let textTop: CGFloat = 50
    private static let textHeight: CGFloat = 74

    init(localizer: Localizer, theme: KeelTheme) {
        self.localizer = localizer
        self.theme = theme
        pictureSwitch = KeelSwitch(isOn: true, theme: theme)
        exportButton = KeelButton(title: "", size: .medium, theme: theme)
        cancelButton = KeelButton(title: "", size: .medium, theme: theme)
        saveButton = KeelButton(title: "", role: .primary, size: .medium, theme: theme)
        super.init(frame: .zero)
        textView.delegate = textView
        textView.onChange = { [weak self] in self?.onChange?() }
        textView.onFocus = { [weak self] in self?.needsDisplay = true }
        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        addSubview(scrollView)
        pictureSwitch.onToggle = { [weak self] _ in self?.onChange?() }
        for view in [pictureSwitch, exportButton, cancelButton, saveButton] { addSubview(view) }
        colorText()
        takesKeyboard(first: { [weak self] in self?.textView })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ localizer: Localizer) {
        self.localizer = localizer
        exportButton.title = localizer.string("problem.export")
        cancelButton.title = localizer.string("problem.cancel")
        saveButton.title = localizer.string("problem.save")
        pictureSwitch.setAccessibilityLabel(localizer.string("problem.pictures"))
        textView.setAccessibilityLabel(localizer.string("problem.text"))
        textView.placeholder = localizer.string("problem.placeholder")
        needsLayout = true
        needsDisplay = true
    }

    private func colorText() {
        textView.theme = theme
    }

    private func wrapped(_ key: String, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: localizer.string(key), attributes: KeelTypography.attributes(
            style: .callout, color: color, tabularDigits: false, lineBreakMode: .byWordWrapping
        ))
    }

    private struct Places {
        var text = CGRect.zero, row = CGRect.zero, note = CGRect.zero, problem = CGRect.zero, foot = CGRect.zero
    }

    private func places(forWidth width: CGFloat) -> Places {
        let inner = width - Self.edge * 2
        func height(_ text: NSAttributedString) -> CGFloat {
            ceil(text.boundingRect(with: CGSize(width: inner, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        }
        var places = Places()
        places.text = CGRect(x: Self.edge, y: Self.textTop, width: inner, height: Self.textHeight)
        places.row = CGRect(x: Self.edge, y: places.text.maxY + 12, width: inner, height: 22)
        places.note = CGRect(x: Self.edge, y: places.row.maxY + 10, width: inner, height: height(wrapped("problem.note", theme.muted)))
        var end = places.note.maxY
        if let problem {
            places.problem = CGRect(x: Self.edge, y: end + 8, width: inner, height: height(wrapped(problem, theme.danger)))
            end = places.problem.maxY
        }
        places.foot = CGRect(x: Self.edge, y: end + 16, width: inner, height: 28)
        return places
    }

    func height(forWidth width: CGFloat) -> CGFloat { places(forWidth: width).foot.maxY + 18 }

    override func layout() {
        super.layout()
        let places = places(forWidth: bounds.width)
        scrollView.frame = places.text.insetBy(dx: 1, dy: 1)
        textView.minSize = scrollView.contentSize
        textView.setFrameSize(CGSize(width: scrollView.contentSize.width, height: max(scrollView.contentSize.height, textView.frame.height)))
        let switchSize = KeelMetrics.switchSize
        pictureSwitch.frame = CGRect(
            x: places.row.maxX - switchSize.width, y: places.row.midY - max(20, switchSize.height) / 2,
            width: switchSize.width, height: max(20, switchSize.height)
        )
        let export = exportButton.intrinsicContentSize, cancel = cancelButton.intrinsicContentSize, save = saveButton.intrinsicContentSize
        exportButton.frame = CGRect(x: places.foot.minX, y: places.foot.midY - export.height / 2, width: export.width, height: export.height)
        saveButton.frame = CGRect(x: places.foot.maxX - save.width, y: places.foot.midY - save.height / 2, width: save.width, height: save.height)
        cancelButton.frame = CGRect(
            x: saveButton.frame.minX - 8 - cancel.width, y: places.foot.midY - cancel.height / 2, width: cancel.width, height: cancel.height
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        let places = places(forWidth: bounds.width)
        KeelTypography.drawSingleLine(
            localizer.string("problem.title"), in: CGRect(x: Self.edge, y: 18, width: bounds.width - Self.edge * 2, height: 20),
            font: KeelTypography.font(.headline, emphasized: true, tabularDigits: false), color: theme.text, alignment: .left
        )
        KeelDrawing.fillRoundedRect(places.text, radius: 7, color: theme.controlFill)
        let isFocused = textView.window != nil && textView.window?.firstResponder === textView
        let frame = NSBezierPath(roundedRect: places.text.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        frame.lineWidth = isFocused ? 2 : 1
        (isFocused ? theme.tint : theme.line).setStroke()
        frame.stroke()
        KeelTypography.drawSingleLine(
            localizer.string("problem.pictures"),
            in: CGRect(x: places.row.minX, y: places.row.minY, width: pictureSwitch.frame.minX - 10 - places.row.minX, height: places.row.height),
            font: KeelTypography.font(.body, tabularDigits: false), color: theme.text, alignment: .left
        )
        let options: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        wrapped("problem.note", theme.muted).draw(with: places.note, options: options)
        if let problem { wrapped(problem, theme.danger).draw(with: places.problem, options: options) }
    }

    override func accessibilityChildren() -> [Any]? {
        let places = places(forWidth: bounds.width)
        var texts = [
            (localizer.string("problem.title"), CGRect(x: Self.edge, y: 18, width: bounds.width - Self.edge * 2, height: 20)),
            (localizer.string("problem.note"), places.note)
        ]
        if let problem { texts.append((localizer.string(problem), places.problem)) }
        return texts.map { PageAccessibilityElement.make(label: $0, rect: $1, in: self) } + (super.accessibilityChildren() ?? [])
    }
}

/// A field of several lines. Tab goes on to the next control, as in every other field.
@MainActor
final class ProblemTextView: NSTextView, NSTextViewDelegate {
    var onChange: (() -> Void)?
    var onFocus: (() -> Void)?
    var placeholder = "" {
        didSet {
            setAccessibilityPlaceholderValue(placeholder)
            needsDisplay = true
        }
    }
    var theme = KeelTheme.default {
        didSet {
            let style = NSMutableParagraphStyle()
            (style.minimumLineHeight, style.maximumLineHeight) = (KeelTypography.lineHeight(18), KeelTypography.lineHeight(18))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: KeelTypography.font(.body, tabularDigits: false), .foregroundColor: theme.text, .paragraphStyle: style
            ]
            typingAttributes = attributes
            textStorage?.setAttributes(attributes, range: NSRange(location: 0, length: textStorage?.length ?? 0))
            insertionPointColor = theme.text
            needsDisplay = true
        }
    }

    override init(frame: NSRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        isRichText = false
        drawsBackground = false
        allowsUndo = true
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainerInset = CGSize(width: 5, height: 8)
        textContainer?.widthTracksTextView = true
    }

    static func make() -> ProblemTextView {
        let storage = NSTextStorage()
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        let view = ProblemTextView(frame: .zero, textContainer: container)
        view.ownStorage = storage
        return view
    }

    /// The text view holds everything but the storage.
    private var ownStorage: NSTextStorage?

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func insertTab(_ sender: Any?) { window?.selectNextKeyView(sender) }
    override func insertBacktab(_ sender: Any?) { window?.selectPreviousKeyView(sender) }

    override func becomeFirstResponder() -> Bool {
        defer { onFocus?() }
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        defer { onFocus?() }
        return super.resignFirstResponder()
    }

    func textDidChange(_ notification: Notification) {
        needsDisplay = true
        onChange?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        KeelTypography.drawSingleLine(
            placeholder, in: CGRect(x: 10, y: 8, width: bounds.width - 20, height: KeelTypography.lineHeight(18)),
            font: KeelTypography.font(.body, tabularDigits: false), color: theme.muted, alignment: .left
        )
    }
}
