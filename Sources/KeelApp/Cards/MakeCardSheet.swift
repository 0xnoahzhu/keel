import AppKit
import KeelCore
import KeelDomain
import KeelUI
import UniformTypeIdentifiers

/// File › Make Card… (`PLAN.md` `A61`): the card at the left, at the right what it is about, its look and what it shows.
@MainActor
final class MakeCardSheet: KeelFlippedView, KeelThemeable {
    static let sheetId = CardDesk.sheetId

    var theme: KeelTheme {
        didSet {
            overlay.theme = theme
            body.theme = theme
        }
    }

    let body: MakeCardView
    private let store: KeelStore
    private let overlay: KeelSheetOverlayView
    /// Where Save writes. The tests give a folder of their own.
    static var picturesFolder: () -> URL? = { FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first }
    /// Asks for another place when that folder cannot be written.
    static var askForPlace: @MainActor (NSWindow, String) async -> URL? = { window, name in
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = name
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }
    private var shownAt: Date?
    private var later: Task<Void, Never>?

    init(store: KeelStore, theme: KeelTheme) {
        self.store = store
        self.theme = theme
        body = MakeCardView(localizer: store.localizer, theme: theme, log: store.log)
        overlay = KeelSheetOverlayView(cardSize: MakeCardView.size, contentView: body, theme: theme)
        super.init(frame: .zero)
        addSubview(overlay)
        overlay.setAccessibilityLabel(store.localizer.string("cards.title"))
        overlay.onCancel = { [weak self] in self?.close() }
        body.closeButton.onAction = { [weak self] in self?.close() }
        body.aboutButton.onSelect = { [weak self] id in
            guard let self, let place = Int(id), let all = self.body.model?.choices.flatMap(\.self), all.indices.contains(place) else { return }
            self.store.cards.choose(all[place].subject)
        }
        body.picker.onPick = { [weak self] style in self?.choose(style) }
        body.amountSwitch.onToggle = { [store] isOn in Task { await store.cards.showAmount(isOn) } }
        body.quantitySwitch.onToggle = { [store] isOn in Task { await store.cards.showQuantity(isOn) } }
        body.copyButton.onAction = { [weak self] in self?.copy() }
        body.saveButton.onAction = { [weak self] in self?.save() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        overlay.frame = bounds
    }

    private func close() { store.cards.close() }

    /// Taken off the window: the page ends, and nobody looks at the candles any more.
    func end() {
        later?.cancel()
        body.page.end()
        store.cards.closed()
        removeFromSuperview()
    }

    /// A card that lives follows the market, but not faster than one can read.
    func reload() {
        guard let model = store.cards.model() else {
            close()
            return
        }
        let isSameCard = body.model.map { $0.subject == model.subject && $0.style == model.style && $0.page.options == model.page.options } ?? false
        if model.isLive, isSameCard, model != body.model, let shownAt, store.clock.now.timeIntervalSince(shownAt) < 1 {
            guard later == nil else { return }
            later = Task { [weak self] in
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.later = nil
                self.shownAt = nil
                self.reload()
            }
            return
        }
        shownAt = store.clock.now
        body.page.standsStill = store.reduceMotion || theme.reduceMotion
        body.show(model, localizer: store.localizer)
    }

    // MARK: - The Styles by Key

    private func choose(_ style: CardStyle) {
        // A dimmed one says why it is.
        if let reason = body.model?.reason(against: style) { return body.say(reason) }
        body.say("")
        Task { [store] in await store.cards.choose(style) }
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 36, 76: save()
        case 123: step(-1, 0)
        case 124: step(1, 0)
        case 125: step(0, 1)
        case 126: step(0, -1)
        default: super.keyDown(with: event)
        }
    }

    /// Left and right go through all styles, up and down a row of the small pictures; dimmed ones are passed over.
    private func step(_ across: Int, _ down: Int) {
        guard let model = body.model else { return }
        var next = MakeCardView.neighbor(of: model.style, across: across, down: down)
        while let dimmed = next, model.reason(against: dimmed) != nil { next = MakeCardView.neighbor(of: dimmed, across: across, down: down) }
        if let next { choose(next) }
    }

    // MARK: - Copy and Save

    private func work(_ task: @escaping @MainActor (Data) async -> String, failing: String) {
        guard !body.isWorking else { return }
        body.isWorking = true
        body.say("")
        Task { @MainActor [store, body] in
            do {
                let picture = try await body.page.picture()
                body.say(store.localizer.string(await task(picture)))
            } catch {
                store.log.failed("make the picture of a card", error)
                body.say(store.localizer.string(failing))
            }
            body.isWorking = false
        }
    }

    private func copy() {
        work({ picture in
            let board = NSPasteboard.general
            board.clearContents()
            return board.setData(picture, forType: .png) ? "cards.copied" : "cards.notCopied"
        }, failing: "cards.notDrawn")
    }

    private func save() {
        guard let page = body.model?.page else { return }
        let name = Self.fileName(page)
        work({ [weak self, store] picture in
            let folder = Self.picturesFolder()
            do {
                guard let folder else { throw CocoaError(.fileNoSuchFile) }
                let place = try await Task.detached { try Self.write(picture, named: name, in: folder) }.value
                store.log.write(.app, "card-saved", ["style": page.style.number, "bytes": picture.count, "isRenamed": place.lastPathComponent != name + ".png"])
                return "cards.saved"
            } catch {
                store.log.failed("save a card into Pictures", error)
            }
            self?.body.say(store.localizer.string("cards.notSaved"))
            guard let window = self?.window, let place = await Self.askForPlace(window, name + ".png") else { return "cards.notSaved" }
            do {
                // The panel has asked whether a file that exists is to go.
                try picture.write(to: place, options: .atomic)
                return "cards.savedElsewhere"
            } catch {
                store.log.failed("save a card", error)
                return "cards.notSaved"
            }
        }, failing: "cards.notDrawn")
    }

    /// `Keel NVDA 2026-12-04`, without anything that a file system would not take.
    static func fileName(_ page: CardPage) -> String {
        let title = page.card.title.map { $0.isLetter || $0.isNumber || " .-".contains($0) ? $0 : "-" }
        return "Keel \(String(title)) \(page.card.date.replacing("/", with: "-"))"
    }

    /// Under this name, or under the next one that is free: a picture that is there is never written over.
    nonisolated static func write(_ data: Data, named name: String, in folder: URL) throws -> URL {
        for number in 1...9_999 {
            let place = folder.appendingPathComponent(number == 1 ? "\(name).png" : "\(name) \(number).png")
            do {
                try data.write(to: place, options: .withoutOverwriting)
                return place
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }
}

@MainActor
final class MakeCardView: KeelFlippedView {
    static let size = CGSize(width: 900, height: 740)
    private static let left: CGFloat = 498

    var theme: KeelTheme {
        didSet {
            for button in [copyButton, saveButton] { button.theme = theme }
            closeButton.theme = theme
            aboutButton.theme = theme
            amountSwitch.theme = theme
            quantitySwitch.theme = theme
            picker.theme = theme
            page.ground = theme.sunk
            foot.theme = theme
            needsDisplay = true
        }
    }

    let page: CardPageView
    let closeButton: KeelIconButton
    let aboutButton: KeelPopUpButton
    let picker: CardStylePicker
    let amountSwitch: KeelSwitch
    let quantitySwitch: KeelSwitch
    private let corners = KeelFlippedView()
    let copyButton: KeelButton
    let saveButton: KeelButton
    private(set) var model: CardWindowModel?
    /// What Copy or Save did.
    private(set) var said = ""
    var isWorking = false { didSet { syncButtons() } }
    private let scroll = NSScrollView()
    private let status = KeelFlippedView()
    private let foot: CardFootnoteView
    private var localizer: Localizer
    private var styleToReveal: CardStyle?

    init(localizer: Localizer, theme: KeelTheme, log: KeelLog) {
        self.localizer = localizer
        self.theme = theme
        page = CardPageView(log: log)
        page.ground = theme.sunk
        foot = CardFootnoteView(theme: theme)
        closeButton = KeelIconButton(symbolName: "xmark", accessibilityTitle: localizer.string("cards.close"), theme: theme)
        aboutButton = KeelPopUpButton(options: [], accessibilityLabel: localizer.string("cards.about"), theme: theme)
        picker = CardStylePicker(localizer: localizer, theme: theme)
        amountSwitch = KeelSwitch(accessibilityLabel: localizer.string("cards.amount"), theme: theme)
        quantitySwitch = KeelSwitch(accessibilityLabel: localizer.string("cards.shares"), theme: theme)
        copyButton = KeelButton(title: localizer.string("cards.copy"), size: .medium, theme: theme)
        saveButton = KeelButton(title: localizer.string("cards.save"), role: .primary, size: .medium, theme: theme)
        super.init(frame: .zero)
        scroll.documentView = picker
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        status.setAccessibilityElement(true)
        status.setAccessibilityRole(.staticText)
        // The page lies on the two left corners of the sheet, inside its edge. What cuts them is wider than the page, so that its right
        // corners cut nothing.
        corners.wantsLayer = true
        corners.layer?.cornerRadius = KeelMetrics.sheetCornerRadius - 1
        corners.layer?.masksToBounds = true
        page.clipsToBounds = true
        corners.addSubview(page)
        for view in [corners, closeButton, aboutButton, scroll, amountSwitch, quantitySwitch, status, foot, copyButton, saveButton] as [NSView] { addSubview(view) }
        page.onDrawn = { [weak self] in self?.syncButtons() }
        syncButtons()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ next: CardWindowModel, localizer: Localizer) {
        let isNewStyle = next.style != model?.style
        if next.subject != model?.subject { say("") }
        model = next
        self.localizer = localizer
        closeButton.accessibilityTitle = localizer.string("cards.close")
        closeButton.toolTip = "\(localizer.string("cards.close")) (Esc)"
        aboutButton.setAccessibilityLabel(localizer.string("cards.about"))
        amountSwitch.setAccessibilityLabel(localizer.string("cards.amount"))
        copyButton.title = localizer.string("cards.copy")
        saveButton.title = localizer.string("cards.save")
        let all = next.choices.flatMap(\.self)
        aboutButton.options = all.enumerated().map { KeelMenuChoiceOption(id: String($0.offset), title: $0.element.name) }
        aboutButton.selectedId = all.firstIndex { $0.subject == next.subject }.map(String.init)
        amountSwitch.isOn = next.showsAmount
        amountSwitch.isEnabled = next.amountReason == nil
        amountSwitch.toolTip = next.amountReason
        amountSwitch.setAccessibilityHelp(next.amountReason)
        quantitySwitch.isOn = next.showsQuantity
        quantitySwitch.isEnabled = next.quantityReason == nil
        quantitySwitch.toolTip = next.quantityReason
        quantitySwitch.setAccessibilityLabel(quantityWord)
        quantitySwitch.setAccessibilityHelp(next.quantityReason)
        picker.show(next, localizer: localizer)
        page.show(next.page)
        foot.text = footnote
        syncButtons()
        needsLayout = true
        needsDisplay = true
        if isNewStyle {
            styleToReveal = next.style
            layoutSubtreeIfNeeded()
            revealStyle()
        }
    }

    /// The chosen style comes into sight, once the sheet has its size: in a list without a height every style would be out of sight.
    private func revealStyle() {
        guard let style = styleToReveal, bounds.height > 0 else { return }
        styleToReveal = nil
        picker.scrollToVisible(picker.frame(of: style).insetBy(dx: 0, dy: -8))
    }

    private var quantityWord: String { localizer.string(model?.isAboutContracts == true ? "cards.contracts" : "cards.shares") }

    func say(_ text: String) {
        guard text != said else { return }
        said = text
        status.setAccessibilityLabel(text)
        status.setAccessibilityValue(text)
        needsDisplay = true
        guard !text.isEmpty, let window else { return }
        NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
    }

    /// What stands at the foot of the card: that it lives, or why it is not as it should be.
    var footnote: String {
        guard let model else { return "" }
        if model.style.drawsCandles, model.candles == .waiting { return localizer.string("cards.waiting") }
        if let reason = model.insteadReason { return reason }
        return model.isLive ? localizer.string("cards.live") : ""
    }

    private func syncButtons() {
        let isWaiting = model.map { $0.candles == .waiting && $0.style.drawsCandles } ?? true
        let isReady = !isWorking && !isWaiting && page.drawn != nil
        copyButton.isEnabled = isReady
        saveButton.isEnabled = isReady
    }

    // MARK: Order of the Styles

    /// Each group begins a row of its own.
    static let rows: [[CardStyle]] = [CardStyle.all.filter(\.isQuiet), CardStyle.all.filter { !$0.isQuiet }].flatMap { group in
        stride(from: 0, to: group.count, by: 3).map { Array(group[$0..<min($0 + 3, group.count)]) }
    }

    static func neighbor(of style: CardStyle, across: Int, down: Int) -> CardStyle? {
        guard let row = rows.firstIndex(where: { $0.contains(style) }), let column = rows[row].firstIndex(of: style),
              let place = CardStyle.all.firstIndex(of: style) else { return nil }
        if down != 0 { return rows.indices.contains(row + down) ? rows[row + down][min(column, rows[row + down].count - 1)] : nil }
        return CardStyle.all.indices.contains(place + across) ? CardStyle.all[place + across] : nil
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let x = Self.left + 20, right = bounds.width - 20, caption: CGFloat = 78
        corners.frame = CGRect(x: 1, y: 1, width: Self.left - 1 + KeelMetrics.sheetCornerRadius, height: bounds.height - 2)
        page.frame = CGRect(x: 0, y: 0, width: Self.left - 1, height: corners.frame.height)
        closeButton.frame = CGRect(x: right - 18, y: 16, width: 24, height: 24)
        let aboutHeight = aboutButton.intrinsicContentSize.height
        aboutButton.frame = CGRect(x: x + caption, y: 56 + (40 - aboutHeight) / 2, width: right - x - caption, height: aboutHeight)
        foot.frame = CGRect(x: 12, y: bounds.height - 34, width: Self.left - 24, height: 18)
        let bottom = bounds.height - 68, showing = bottom - 40
        scroll.frame = CGRect(x: x + caption - 5, y: 102, width: bounds.width - x - caption + 3, height: max(80, showing - 8 - 102))
        picker.frame = CGRect(x: 0, y: 0, width: scroll.frame.width, height: picker.neededHeight)
        let size = amountSwitch.intrinsicContentSize
        amountSwitch.frame = CGRect(x: x + caption, y: showing + (40 - size.height) / 2, width: size.width, height: size.height)
        let second = amountSwitch.frame.maxX + 8 + KeelTypography.measureSingleLine(localizer.string("cards.amount"), font: Self.font).width + 24
        quantitySwitch.frame = CGRect(x: second, y: amountSwitch.frame.minY, width: size.width, height: size.height)
        var end = right
        for button in [saveButton, copyButton] {
            let size = button.intrinsicContentSize
            button.frame = CGRect(x: end - size.width, y: bottom + (68 - size.height) / 2, width: size.width, height: size.height)
            end = button.frame.minX - 8
        }
        status.frame = CGRect(x: x, y: bottom + 10, width: max(0, end - x), height: 48)
        revealStyle()
    }

    private static let font = KeelTypography.font(.body)

    override func draw(_ dirtyRect: NSRect) {
        let x = Self.left + 20
        theme.separator.setFill()
        CGRect(x: Self.left - 0.5, y: 0, width: 0.5, height: bounds.height).fill()
        func text(_ text: String, _ place: CGRect, _ color: NSColor, font: NSFont = MakeCardView.font) {
            KeelTypography.drawSingleLine(text, in: place, font: font, color: color, alignment: .left)
        }
        text(localizer.string("cards.title"), CGRect(x: x, y: 18, width: 260, height: 20), theme.text, font: KeelTypography.systemFont(ofSize: 15, weight: .bold))
        text(localizer.string("cards.about"), CGRect(x: x, y: 66, width: 76, height: 20), theme.muted)
        text(localizer.string("cards.style"), CGRect(x: x, y: 104, width: 76, height: 20), theme.muted)
        text(localizer.string("cards.show"), CGRect(x: x, y: amountSwitch.frame.midY - 10, width: 76, height: 20), theme.muted)
        for (control, word) in [(amountSwitch, localizer.string("cards.amount")), (quantitySwitch, quantityWord)] {
            text(word, CGRect(x: control.frame.maxX + 8, y: control.frame.midY - 10, width: 90, height: 20), control.isEnabled ? theme.text : theme.faint)
        }
        let small = KeelTypography.systemFont(ofSize: 12, weight: .regular)
        if !said.isEmpty {
            let lines = KeelTypography.inTwoLines(said, font: small, width: status.frame.width)
            for (place, line) in lines.enumerated() {
                text(line, CGRect(x: x, y: status.frame.midY - CGFloat(lines.count) * 7.5 + CGFloat(place) * 15, width: status.frame.width, height: 15), theme.muted, font: small)
            }
        }
    }
}

/// One quiet line under the card.
@MainActor
final class CardFootnoteView: KeelFlippedView {
    var theme: KeelTheme { didSet { needsDisplay = true } }
    var text = "" {
        didSet {
            guard text != oldValue else { return }
            setAccessibilityLabel(text)
            setAccessibilityValue(text)
            setAccessibilityElement(!text.isEmpty)
            needsDisplay = true
        }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        KeelTypography.drawSingleLine(text, in: bounds, font: KeelTypography.systemFont(ofSize: 12, weight: .regular), color: theme.muted, alignment: .center)
    }
}
