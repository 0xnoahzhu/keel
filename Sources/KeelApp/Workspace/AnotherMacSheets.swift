import AppKit
import KeelCore
import KeelUI
import UniformTypeIdentifiers

/// `Export for Another Mac` and `Import from Another Mac` (`PLAN.md` A50, `mac-export.png`, `mac-import.png`).
@MainActor
final class AnotherMacSheet: KeelFlippedView, KeelThemeable {
    static let cardWidth: CGFloat = 480
    /// `app.nevorix.keel.file`, as the `Info.plist` declares it.
    static let fileType = UTType(filenameExtension: AnotherMac.fileExtension, conformingTo: .data) ?? .data

    var theme: KeelTheme {
        didSet {
            overlay.theme = theme
            body.theme = theme
        }
    }

    /// The panel of macOS that asks where to put the file. A test answers in its place.
    var chooseSavePlace: @MainActor (NSWindow?, String) async -> URL? = AnotherMacSheet.askForPlace
    /// The Share menu of macOS beside a button. It says whether the file went anywhere.
    var share: @MainActor (URL, NSView) async -> Bool = { file, button in await AnotherMacShareMenu().show(file, beside: button) }

    let store: KeelStore
    let isExport: Bool
    let body: AnotherMacSheetView
    private let overlay: KeelSheetOverlayView

    init(store: KeelStore, isExport: Bool, theme: KeelTheme) {
        self.store = store
        self.isExport = isExport
        self.theme = theme
        body = AnotherMacSheetView(content: Self.content(of: store, isExport: isExport), theme: theme)
        overlay = KeelSheetOverlayView(
            cardSize: CGSize(width: Self.cardWidth, height: body.height(forWidth: Self.cardWidth)), contentView: body, theme: theme
        )
        super.init(frame: .zero)
        addSubview(overlay)
        overlay.onCancel = { [weak self] in self?.cancel() }
        body.cancelButton.onAction = { [weak self] in self?.cancel() }
        body.secondButton.onAction = { [weak self] in self?.shareFile() }
        body.mainButton.onAction = { [weak self] in self?.goOn() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func reload() {
        let content = Self.content(of: store, isExport: isExport)
        body.show(content)
        overlay.setAccessibilityLabel(content.title)
        overlay.cardSize = CGSize(width: Self.cardWidth, height: body.height(forWidth: Self.cardWidth))
    }

    override func layout() {
        super.layout()
        overlay.frame = bounds
    }

    private static func content(of store: KeelStore, isExport: Bool) -> AnotherMacSheetContent {
        let localizer = store.localizer
        if isExport {
            let model = store.anotherMac.exportViewModel(in: store)
            return AnotherMacSheetContent(
                title: localizer.string("mac.export.title"), file: .init(name: model.fileName, contents: model.contents),
                paragraphs: [localizer.string("mac.export.what"), model.remark, localizer.string("mac.export.care")].compactMap(\.self), problem: model.problem,
                cancelTitle: localizer.string("mac.export.cancel"), secondTitle: localizer.string("mac.export.share"),
                mainTitle: localizer.string("mac.export.save"), isBusy: model.isWorking
            )
        }
        let model = store.anotherMac.importViewModel(in: store)
        let hasSomething = model.canImport || (model.isWorking && !model.rows.isEmpty)
        return AnotherMacSheetContent(
            title: model.title, subtitle: model.subtitle, rows: model.rows, paragraphs: [model.remark].compactMap(\.self), problem: model.problem,
            foot: hasSomething ? localizer.string("mac.import.foot") : nil,
            cancelTitle: localizer.string(hasSomething || model.isWorking ? "mac.import.cancel" : "mac.import.close"),
            mainTitle: hasSomething ? localizer.string("mac.import.ok") : nil, isBusy: model.isWorking
        )
    }

    // MARK: Buttons

    /// Return is the blue button, or Close when there is none. The sheet has the keyboard, and what it does not use climbs here.
    override func keyDown(with event: NSEvent) {
        guard event.keyCode == 36 || event.keyCode == 76, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else {
            return super.keyDown(with: event)
        }
        let button = body.mainButton.isHidden ? body.cancelButton : body.mainButton
        if button.isEnabled, !event.isARepeat { button.onAction?() }
    }

    private func cancel() {
        if isExport {
            store.closeSheet(AnotherMac.exportSheetId)
        } else {
            store.anotherMac.cancelImport()
        }
    }

    private func goOn() {
        Task { @MainActor [store] in
            if !isExport {
                await store.anotherMac.confirmImport()
            } else if let place = await chooseSavePlace(window, store.anotherMac.fileName) {
                await store.anotherMac.save(to: place)
            }
        }
    }

    private func shareFile() {
        Task { @MainActor [store] in
            guard let file = await store.anotherMac.fileToShare() else { return }
            if await share(file, body.secondButton) { store.anotherMac.wasShared() }
        }
    }

    private static func askForPlace(over window: NSWindow?, name: String) async -> URL? {
        guard let window else { return nil }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [fileType]
        panel.nameFieldStringValue = name
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }

    /// `Import…`: the panel of macOS. Every file can be chosen; one that is not Keel's is refused in words.
    static func askForFile(over window: NSWindow?) async -> URL? {
        guard let window else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [fileType, .data]
        return await panel.beginSheetModal(for: window) == .OK ? panel.url : nil
    }
}

/// The Share menu of macOS, until something was chosen in it and has the file, or it was closed.
@MainActor
final class AnotherMacShareMenu: NSObject, @MainActor NSSharingServicePickerDelegate, @MainActor NSSharingServiceDelegate {
    private var answer: CheckedContinuation<Bool, Never>?
    private var picker: NSSharingServicePicker?

    func show(_ file: URL, beside button: NSView) async -> Bool {
        await withCheckedContinuation { continuation in
            answer = continuation
            let picker = NSSharingServicePicker(items: [file])
            picker.delegate = self
            self.picker = picker
            picker.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        }
    }

    private func finish(_ isShared: Bool) {
        answer?.resume(returning: isShared)
        answer = nil
        picker = nil
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { finish(false) }
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker, delegateFor sharingService: NSSharingService) -> (any NSSharingServiceDelegate)? {
        self
    }

    func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) { finish(true) }

    func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) { finish(false) }
}

struct AnotherMacSheetContent {
    struct File {
        let name: String
        let contents: String
    }

    let title: String
    var subtitle = ""
    var file: File?
    var rows: [ImportFromMacViewModel.Row] = []
    var paragraphs: [String] = []
    var problem: String?
    var foot: String?
    let cancelTitle: String
    var secondTitle: String?
    var mainTitle: String?
    var isBusy = false
}

@MainActor
final class AnotherMacSheetView: KeelFlippedView {
    var theme: KeelTheme {
        didSet {
            for button in [cancelButton, secondButton, mainButton] { button.theme = theme }
            needsDisplay = true
        }
    }

    let cancelButton: KeelButton
    let secondButton: KeelButton
    let mainButton: KeelButton
    private(set) var content: AnotherMacSheetContent

    private static let edge: CGFloat = 20
    private static let inset: CGFloat = 12

    init(content: AnotherMacSheetContent, theme: KeelTheme) {
        self.content = content
        self.theme = theme
        cancelButton = KeelButton(title: "", size: .medium, theme: theme)
        secondButton = KeelButton(title: "", size: .medium, theme: theme)
        mainButton = KeelButton(title: "", role: .primary, size: .medium, theme: theme)
        super.init(frame: .zero)
        for button in [cancelButton, secondButton, mainButton] { addSubview(button) }
        show(content)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func show(_ next: AnotherMacSheetContent) {
        content = next
        cancelButton.title = next.cancelTitle
        secondButton.title = next.secondTitle ?? ""
        secondButton.isHidden = next.secondTitle == nil
        mainButton.title = next.mainTitle ?? ""
        mainButton.isHidden = next.mainTitle == nil
        for button in [cancelButton, secondButton, mainButton] { button.isEnabled = !next.isBusy }
        needsLayout = true
        needsDisplay = true
    }

    // MARK: Places

    /// A text on several lines, and its place.
    private struct Block {
        let text: NSAttributedString
        let rect: CGRect
    }

    private struct Places {
        var box = CGRect.zero
        var lines: [CGFloat] = []
        var rows: [CGRect] = []
        var blocks: [Block] = []
        var problem: CGRect?
        var buttons = CGRect.zero
    }

    private func attributed(_ text: String, _ style: KeelTextStyle, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: text, attributes: KeelTypography.attributes(
            style: style, color: color, tabularDigits: false, lineBreakMode: .byWordWrapping
        ))
    }

    private func block(_ text: String, _ style: KeelTextStyle, _ color: NSColor, x: CGFloat, y: CGFloat, width: CGFloat) -> Block {
        block(attributed(text, style, color), x: x, y: y, width: width)
    }

    private func block(_ text: NSAttributedString, x: CGFloat, y: CGFloat, width: CGFloat) -> Block {
        let size = text.boundingRect(with: CGSize(width: width, height: 2_000), options: .usesLineFragmentOrigin)
        return Block(text: text, rect: CGRect(x: x, y: y, width: width, height: ceil(size.height)))
    }

    private var footWidth: CGFloat {
        let shown = [cancelButton, secondButton, mainButton].filter { !$0.isHidden }
        return shown.reduce(0) { $0 + $1.intrinsicContentSize.width + 8 }
    }

    private func places(forWidth width: CGFloat) -> Places {
        var places = Places(), y: CGFloat = KeelPanelCloseButton.headHeight
        let inner = width - Self.edge * 2
        if !content.subtitle.isEmpty {
            let line = block(content.subtitle, .callout, theme.muted, x: Self.edge, y: y, width: inner)
            places.blocks.append(line)
            y = line.rect.maxY + 10
        }
        if content.file != nil {
            places.box = CGRect(x: Self.edge, y: y, width: inner, height: 58)
            y = places.box.maxY
        } else if !content.rows.isEmpty {
            let start = y
            for row in content.rows {
                if y > start { places.lines.append(y) }
                var height: CGFloat = 34
                if !row.text.isEmpty {
                    let text = block(row.text, .callout, theme.muted, x: Self.edge + Self.inset, y: y + 25, width: inner - Self.inset * 2)
                    places.blocks.append(text)
                    height = text.rect.maxY + 9 - y
                }
                places.rows.append(CGRect(x: Self.edge, y: y, width: inner, height: height))
                y += height
            }
            places.box = CGRect(x: Self.edge, y: start, width: inner, height: y - start)
        }
        for paragraph in content.paragraphs {
            // In the import it is the answer itself, in the export an explanation.
            let text = block(PanelLook.sentence(paragraph, color: content.file == nil ? theme.text : theme.muted), x: Self.edge, y: y + 10, width: inner)
            places.blocks.append(text)
            y = text.rect.maxY
        }
        if let problem = content.problem {
            let text = block(problem, .callout, theme.danger, x: Self.edge + 20, y: y + 10, width: inner - 20)
            places.blocks.append(text)
            places.problem = text.rect
            y = text.rect.maxY
        }
        places.buttons = CGRect(x: Self.edge, y: y + 20, width: inner, height: KeelMetrics.controlHeightMedium)
        if let foot = content.foot {
            var text = block(foot, .callout, theme.muted, x: Self.edge, y: 0, width: inner - footWidth - 8)
            places.buttons.size.height = max(KeelMetrics.controlHeightMedium, text.rect.height)
            text = Block(text: text.text, rect: text.rect.offsetBy(dx: 0, dy: places.buttons.midY - text.rect.height / 2))
            places.blocks.append(text)
        }
        return places
    }

    func height(forWidth width: CGFloat) -> CGFloat { places(forWidth: width).buttons.maxY + 20 }

    override func layout() {
        super.layout()
        let line = places(forWidth: bounds.width).buttons
        var x = line.maxX
        for button in [mainButton, secondButton, cancelButton] where !button.isHidden {
            let size = button.intrinsicContentSize
            x -= size.width
            button.frame = CGRect(x: x, y: line.midY - size.height / 2, width: size.width, height: size.height)
            x -= 8
        }
    }

    // MARK: Drawing

    private var titleRect: CGRect {
        let titleH = KeelTextStyle.title2.lineHeight
        return CGRect(x: Self.edge, y: (KeelPanelCloseButton.headHeight - titleH) * 0.5, width: bounds.width - Self.edge * 2, height: titleH)
    }

    override func draw(_ dirtyRect: NSRect) {
        let places = places(forWidth: bounds.width)
        KeelTypography.drawSingleLine(
            content.title, in: titleRect, font: KeelTypography.font(.title2, tabularDigits: false), color: theme.text, alignment: .left
        )
        if content.file != nil {
            KeelDrawing.fillRoundedRect(places.box, radius: 10, color: theme.sunk)
        } else if !places.box.isEmpty {
            PanelLook.drawBox(places.box, theme: theme)
        }
        for y in places.lines {
            theme.line.setFill()
            CGRect(x: places.box.minX, y: y, width: places.box.width, height: 1).fill()
        }
        if let file = content.file { draw(file, in: places.box) }
        for (row, rect) in zip(content.rows, places.rows) {
            let line = CGRect(x: rect.minX + Self.inset, y: rect.minY + 9, width: rect.width - Self.inset * 2, height: 16)
            let color = row.isSame ? theme.muted : theme.text
            KeelTypography.drawSingleLine(
                row.title, in: line, font: KeelTypography.systemFont(ofSize: 13, weight: row.isSame ? .medium : .bold, tabularDigits: false), color: color, alignment: .left
            )
            KeelTypography.drawSingleLine(row.status, in: line, font: KeelTypography.font(.body), color: color, alignment: .right)
        }
        if let problem = places.problem {
            KeelDrawing.drawSymbol(
                named: "exclamationmark.triangle", in: CGRect(x: Self.edge, y: problem.minY + 1, width: 13, height: 13), pointSize: 12, color: theme.danger
            )
        }
        for block in places.blocks { KeelTypography.withoutHidden(block.text).draw(with: block.rect, options: .usesLineFragmentOrigin) }
    }

    private func draw(_ file: AnotherMacSheetContent.File, in box: CGRect) {
        let icon = CGRect(x: box.minX + Self.inset, y: box.midY - 19, width: 30, height: 38)
        KeelDrawing.fillRoundedRect(icon.insetBy(dx: -1, dy: -1), radius: 5, color: theme.line)
        KeelDrawing.fillRoundedRect(icon, radius: 4, color: theme.panel)
        for bar in 0..<3 {
            KeelDrawing.fillRoundedRect(CGRect(x: icon.minX + 7 + CGFloat(bar) * 6, y: icon.minY + 12, width: 4, height: 14), radius: 1, color: theme.accent)
        }
        let x = icon.maxX + 12, width = box.maxX - Self.inset - icon.maxX - 12
        KeelTypography.drawSingleLine(
            file.name, in: CGRect(x: x, y: box.minY + 13, width: width, height: 16),
            font: KeelTypography.font(.body, emphasized: true, tabularDigits: false), color: theme.text, alignment: .left
        )
        KeelTypography.drawSingleLine(
            file.contents, in: CGRect(x: x, y: box.minY + 29.5, width: width, height: 15),
            font: KeelTypography.font(.callout, tabularDigits: false), color: theme.muted, alignment: .left
        )
    }

    // MARK: VoiceOver

    override func accessibilityChildren() -> [Any]? {
        let places = places(forWidth: bounds.width)
        var texts: [(String, CGRect)] = [(content.title, titleRect)]
        if let file = content.file { texts.append(("\(file.name). \(file.contents)", places.box)) }
        let ofRows = Set(content.rows.map(\.text))
        texts += zip(content.rows, places.rows).map { ("\($0.title): \($0.status). \($0.text)", $1) }
        texts += places.blocks.filter { !ofRows.contains($0.text.string) }.map { ($0.text.string, $0.rect) }
        return texts.map { PageAccessibilityElement.make(label: $0, rect: $1, in: self) } + (super.accessibilityChildren() ?? [])
    }
}
