import AppKit
import KeelCore
import KeelUI
import UniformTypeIdentifiers

/// `Import Trades from IBKR`: the three steps on IBKR's website, and the place for the file that they give
/// (`PLAN.md` A42, `portfolio-import-dark.png`). Keel does not sign in there and downloads nothing.
@MainActor
final class ImportStatementSheet: KeelFlippedView, KeelThemeable {
    static let sheetId = "history.import"
    static let cardWidth: CGFloat = 520
    static let clientPortal = URL(string: "https://www.interactivebrokers.com/sso/Login")

    var theme: KeelTheme {
        didSet {
            overlay.theme = theme
            body.theme = theme
        }
    }

    /// The panel of macOS that asks for a file. A test answers in its place.
    var chooseFile: @MainActor (NSWindow?) async -> URL? = ImportStatementSheet.askForFile
    /// The browser of the person. A test only looks at the address.
    var openInBrowser: @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }

    let store: KeelStore
    let body: ImportStatementView
    private let overlay: KeelSheetOverlayView

    init(store: KeelStore, theme: KeelTheme) {
        self.store = store
        self.theme = theme
        body = ImportStatementView(
            model: store.tradeHistory.importViewModel(localizer: store.localizer), localizer: store.localizer, theme: theme
        )
        overlay = KeelSheetOverlayView(
            cardSize: CGSize(width: Self.cardWidth, height: body.height(forWidth: Self.cardWidth)), contentView: body, theme: theme
        )
        super.init(frame: .zero)
        addSubview(overlay)
        overlay.onCancel = { [weak self] in self?.close() }
        body.cancelButton.onAction = { [weak self] in self?.close() }
        body.portalButton.onAction = { [weak self] in
            guard let self, let address = Self.clientPortal, self.openInBrowser(address) else { return }
            self.body.hasOpenedPortal = true
            self.reload()
        }
        body.chooseButton.onAction = { [weak self] in self?.choose() }
        body.onDrop = { [weak self] in self?.read($0) }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func reload() {
        body.show(store.tradeHistory.importViewModel(localizer: store.localizer), localizer: store.localizer)
        overlay.setAccessibilityLabel(store.localizer.string("import.title"))
        overlay.cardSize = CGSize(width: Self.cardWidth, height: body.height(forWidth: Self.cardWidth))
    }

    override func layout() {
        super.layout()
        overlay.frame = bounds
    }

    private func close() { store.closeSheet(Self.sheetId) }

    private func choose() {
        Task { @MainActor in
            if let file = await chooseFile(window) { read(file) }
        }
    }

    /// The window closes when the trades are in the list, where a line says what came. A wrong file keeps it open.
    private func read(_ file: URL) {
        Task { @MainActor [store, window] in
            guard await store.tradeHistory.importFile(file) else { return }
            store.closeSheet(Self.sheetId)
            // What had the keyboard before was the button of an empty page and is gone with it: the page itself gets it (A117).
            for _ in 0..<50 where superview != nil { try? await Task.sleep(for: .milliseconds(10)) }
            guard let window, superview == nil, store.overlays.sheet == nil else { return }
            let keyboard = KeelKeyboard.of(window)
            if let home = keyboard.home?() { _ = keyboard.give(to: home) }
        }
    }

    private static func askForFile(over window: NSWindow?) async -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.commaSeparatedText]
        guard let window else { return nil }
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }
}

@MainActor
final class ImportStatementView: KeelFlippedView {
    var theme: KeelTheme {
        didSet {
            for button in [portalButton, chooseButton, cancelButton] { button.theme = theme }
            needsDisplay = true
        }
    }

    var onDrop: ((URL) -> Void)?
    var hasOpenedPortal = false

    let portalButton: KeelButton
    let chooseButton: KeelButton
    let cancelButton: KeelButton
    private(set) var model: ImportStatementViewModel
    private var localizer: Localizer
    private var isFileOver = false { didSet { needsDisplay = true } }

    private static let edge: CGFloat = 20
    private static let dropHeight: CGFloat = 84

    init(model: ImportStatementViewModel, localizer: Localizer, theme: KeelTheme) {
        self.model = model
        self.localizer = localizer
        self.theme = theme
        portalButton = KeelButton(title: "", size: .medium, theme: theme)
        chooseButton = KeelButton(title: "", role: .primary, size: .medium, theme: theme)
        cancelButton = KeelButton(title: "", size: .medium, theme: theme)
        super.init(frame: .zero)
        for button in [portalButton, chooseButton, cancelButton] { addSubview(button) }
        StatementDrop.register(self)
        show(model, localizer: localizer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ next: ImportStatementViewModel, localizer: Localizer) {
        model = next
        self.localizer = localizer
        portalButton.title = localizer.string(hasOpenedPortal ? "import.step1.opened" : "import.step1.open")
        chooseButton.title = localizer.string("import.choose")
        chooseButton.isHidden = next.isReading
        cancelButton.title = localizer.string("import.cancel")
        needsLayout = true
        needsDisplay = true
    }

    // MARK: Places

    private struct Places {
        var steps: [CGRect] = []
        var drop = CGRect.zero
        var problem = CGRect.zero
        var foot = CGRect.zero
    }

    private var stepFont: NSFont { KeelTypography.font(.body, tabularDigits: false) }

    /// `**words**` are names on IBKR's pages.
    private func text(ofStep step: Int) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        (style.minimumLineHeight, style.maximumLineHeight) = (KeelTypography.lineHeight(18), KeelTypography.lineHeight(18))
        let whole = NSMutableAttributedString()
        for (place, part) in localizer.string("import.step\(step)").components(separatedBy: "**").enumerated() {
            whole.append(NSAttributedString(string: part, attributes: [
                .font: place.isMultiple(of: 2) ? stepFont : KeelTypography.systemFont(ofSize: 13, weight: .bold, tabularDigits: false),
                .foregroundColor: theme.text, .paragraphStyle: style, .baselineOffset: 1
            ]))
        }
        return whole
    }

    private func textWidth(ofStep step: Int, in width: CGFloat) -> CGFloat {
        width - Self.edge * 2 - 30 - (step == 1 ? portalButton.intrinsicContentSize.width + 10 : 0)
    }

    private func height(of text: NSAttributedString, width: CGFloat) -> CGFloat {
        ceil(text.boundingRect(with: CGSize(width: width, height: 400), options: .usesLineFragmentOrigin).height)
    }

    private func problemText(_ text: String) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        (style.minimumLineHeight, style.maximumLineHeight) = (KeelTypography.lineHeight(17), KeelTypography.lineHeight(17))
        return NSAttributedString(string: text, attributes: [
            .font: KeelTypography.font(.callout, tabularDigits: false), .foregroundColor: theme.danger, .paragraphStyle: style, .baselineOffset: 1
        ])
    }

    private var titleRect: CGRect {
        let titleH = KeelTextStyle.title2.lineHeight
        return CGRect(x: Self.edge, y: (KeelPanelCloseButton.headHeight - titleH) * 0.5, width: bounds.width - Self.edge * 2, height: titleH)
    }

    private func places(forWidth width: CGFloat) -> Places {
        var places = Places(), y: CGFloat = KeelPanelCloseButton.headHeight
        for step in 1...3 {
            let height = max(30, height(of: text(ofStep: step), width: textWidth(ofStep: step, in: width)) + 10)
            places.steps.append(CGRect(x: Self.edge - 8, y: y, width: width - (Self.edge - 8) * 2, height: height))
            y += height
        }
        y += 12
        places.drop = CGRect(x: Self.edge, y: y, width: width - Self.edge * 2, height: Self.dropHeight)
        y += Self.dropHeight
        if let problem = model.problem {
            let height = height(of: problemText(problem), width: width - Self.edge * 2 - 20)
            places.problem = CGRect(x: Self.edge, y: y + 10, width: width - Self.edge * 2, height: height)
            y += 10 + height
        }
        places.foot = CGRect(x: Self.edge, y: y + 20, width: width - Self.edge * 2, height: KeelMetrics.controlHeightMedium)
        return places
    }

    func height(forWidth width: CGFloat) -> CGFloat { places(forWidth: width).foot.maxY + 20 }

    private var dropTextWidth: CGFloat {
        ceil(KeelTypography.measureSingleLine(localizer.string("import.drop"), font: stepFont).width)
    }

    override func layout() {
        super.layout()
        let places = places(forWidth: bounds.width)
        let portal = portalButton.intrinsicContentSize, choose = chooseButton.intrinsicContentSize, cancel = cancelButton.intrinsicContentSize
        portalButton.frame = CGRect(
            x: bounds.width - Self.edge - portal.width, y: places.steps[0].midY - portal.height / 2, width: portal.width, height: portal.height
        )
        let start = places.drop.midX - (dropTextWidth + 10 + choose.width) / 2
        chooseButton.frame = CGRect(x: start + dropTextWidth + 10, y: places.drop.midY - choose.height / 2, width: choose.width, height: choose.height)
        cancelButton.frame = CGRect(
            x: bounds.width - Self.edge - cancel.width, y: places.foot.midY - cancel.height / 2, width: cancel.width, height: cancel.height
        )
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        let places = places(forWidth: bounds.width)
        KeelTypography.drawSingleLine(
            localizer.string("import.title"), in: titleRect,
            font: KeelTypography.font(.title2, tabularDigits: false), color: theme.text, alignment: .left
        )
        for (place, rect) in places.steps.enumerated() {
            let step = place + 1
            if model.markedStep == step { KeelDrawing.fillRoundedRect(rect, radius: 8, color: theme.sunk) }
            let number = CGRect(x: Self.edge, y: rect.midY - 10, width: 20, height: 20)
            KeelDrawing.fillRoundedRect(number, radius: 10, color: theme.sunk)
            KeelTypography.drawSingleLine(
                "\(step)", in: number, font: KeelTypography.font(.subheadline, emphasized: true), color: theme.text, alignment: .center
            )
            let text = text(ofStep: step), width = textWidth(ofStep: step, in: bounds.width), height = height(of: text, width: width)
            text.draw(
                with: CGRect(x: Self.edge + 30, y: rect.midY - height / 2, width: width, height: height),
                options: .usesLineFragmentOrigin
            )
        }

        if isFileOver { KeelDrawing.fillRoundedRect(places.drop, radius: 10, color: theme.hoverOverlay) }
        let frame = NSBezierPath(roundedRect: places.drop.insetBy(dx: 0.75, dy: 0.75), xRadius: 10, yRadius: 10)
        frame.lineWidth = 1.5
        frame.setLineDash([3, 3], count: 2, phase: 0)
        (isFileOver ? theme.tint : theme.line).setStroke()
        frame.stroke()
        if model.isReading {
            KeelTypography.drawSingleLine(localizer.string("import.reading"), in: places.drop, font: stepFont, color: theme.text, alignment: .center)
        } else {
            KeelTypography.drawSingleLine(
                localizer.string("import.drop"),
                in: CGRect(x: chooseButton.frame.minX - 10 - dropTextWidth, y: places.drop.minY, width: dropTextWidth + 1, height: places.drop.height),
                font: stepFont, color: theme.muted, alignment: .left
            )
        }

        if let problem = model.problem {
            KeelDrawing.drawSymbol(
                named: "exclamationmark.triangle", in: CGRect(x: places.problem.minX, y: places.problem.minY + 1, width: 13, height: 13),
                pointSize: 12, color: theme.danger
            )
            problemText(problem).draw(
                with: CGRect(x: places.problem.minX + 20, y: places.problem.minY, width: places.problem.width - 20, height: places.problem.height),
                options: .usesLineFragmentOrigin
            )
        }
        KeelTypography.drawSingleLine(
            localizer.string("import.footer"),
            in: CGRect(x: places.foot.minX, y: places.foot.minY, width: cancelButton.frame.minX - 10 - places.foot.minX, height: places.foot.height),
            font: KeelTypography.font(.callout, tabularDigits: false), color: theme.muted, alignment: .left
        )
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? {
        let places = places(forWidth: bounds.width)
        var texts: [(String, CGRect)] = [(localizer.string("import.title"), titleRect)]
        texts += places.steps.enumerated().map { ("\(localizer.format("import.step.label", $0 + 1)). \(text(ofStep: $0 + 1).string)", $1) }
        texts.append((localizer.string(model.isReading ? "import.reading" : "import.drop"), places.drop))
        if let problem = model.problem { texts.append((problem, places.problem)) }
        texts.append((localizer.string("import.footer"), places.foot))
        return texts.map { PageAccessibilityElement.make(label: $0, rect: $1, in: self) } + (super.accessibilityChildren() ?? [])
    }

    // MARK: A File from Finder

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        isFileOver = !model.isReading && StatementDrop.file(of: sender) != nil
        return isFileOver ? .copy : []
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation { isFileOver ? .copy : [] }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { isFileOver = false }

    override func draggingEnded(_ sender: any NSDraggingInfo) { isFileOver = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard isFileOver, let file = StatementDrop.file(of: sender) else { return false }
        isFileOver = false
        onDrop?(file)
        return true
    }
}
