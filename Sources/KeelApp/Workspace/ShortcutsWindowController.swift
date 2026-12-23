import AppKit
import KeelCore
import KeelUI

/// `Help › Keyboard Shortcuts` (`?`) searchable 3-column auxiliary window (`800 × 600`;
/// `PLAN.md` A09, `GLASS-KIT.md` §6, `settings.html` / `settings.css` `.sg-keys`, `ShortcutsViewModel`).
@MainActor
public final class ShortcutsWindowController: NSWindowController {
    public static let preferredWindowSize = CGSize(
        width: ShortcutsViewModel.width,
        height: ShortcutsViewModel.height
    )

    public let store: KeelStore
    public let viewModel: ShortcutsViewModel
    public let embeddedCardView: NSView
    var card: any AuxiliaryCard { cardView }

    public var theme: KeelTheme {
        didSet {
            var activeWindowTheme = theme
            activeWindowTheme.isWindowInactive = false
            cardView.theme = activeWindowTheme
        }
    }

    public var onUserActivity: (() -> Void)? {
        didSet { cardView.onUserActivity = onUserActivity }
    }

    private let cardView: ShortcutsWindowCardView
    private var observerToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let vm = ShortcutsViewModel(store: store)
        self.viewModel = vm
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        let card = ShortcutsWindowCardView(viewModel: vm, theme: activeTheme)
        self.cardView = card
        self.embeddedCardView = card
        super.init(window: nil)

        vm.onChange = { [weak self] in
            self?.cardView.reloadFromViewModel()
        }
        var lastLanguage: SupportedLanguage?
        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.auxiliaryWindow("settings.shortcuts") != nil
        }, restsWithMainWindow: false) { [weak self] in
            guard let self else { return }
            guard self.store.localizer.language != lastLanguage else { return }
            lastLanguage = self.store.localizer.language
            self.reloadFromViewModel()
        }
        card.reloadFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var searchField: KeelSearchField {
        cardView.searchField
    }

    public func reloadFromViewModel() {
        store.viewModelBuildCount &+= 1
        cardView.reloadFromViewModel()
    }

    /// Clears the live filter when non-empty, or closes the Shortcuts window when already empty (`GLASS-KIT.md` §6).
    public func handleEscapeKey() async {
        onUserActivity?()
        if !viewModel.searchText.isEmpty {
            viewModel.type("")
            reloadFromViewModel()
        } else {
            store.closeAuxiliaryWindow("settings.shortcuts")
        }
    }
}

@MainActor
private final class ShortcutsWindowCardView: KeelFlippedView, KeelThemeable, AuxiliaryCard {
    let viewModel: ShortcutsViewModel
    var isInOwnWindow = false { didSet { needsDisplay = true } }

    var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            searchField.theme = theme
            columnsDocumentView.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    var onUserActivity: (() -> Void)?

    let searchField: KeelSearchField
    private let scrollView = NSScrollView()
    private let columnsDocumentView: ShortcutsColumnsDocumentView

    init(viewModel: ShortcutsViewModel, theme: KeelTheme) {
        self.viewModel = viewModel
        self.theme = theme
        self.searchField = KeelSearchField(
            text: viewModel.searchText,
            placeholder: viewModel.searchPlaceholder,
            accessibilityLabel: viewModel.searchPlaceholder,
            surfaceStyle: .content,
            theme: theme
        )
        self.columnsDocumentView = ShortcutsColumnsDocumentView(theme: theme)
        super.init(frame: CGRect(origin: .zero, size: ShortcutsWindowController.preferredWindowSize))
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        searchField.onTextChanged = { [weak self] typed in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.type(typed)
        }
        searchField.onCancel = { [weak self] in
            guard let self else { return }
            self.onUserActivity?()
            self.viewModel.store.closeAuxiliaryWindow("settings.shortcuts")
        }

        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.documentView = columnsDocumentView

        addSubview(searchField)
        addSubview(scrollView)
        // Typing searches at once.
        takesKeyboard(first: { [weak self] in self?.searchField })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func reloadFromViewModel() {
        setAccessibilityLabel(viewModel.title)
        if searchField.text != viewModel.searchText {
            searchField.text = viewModel.searchText
        }
        searchField.placeholder = viewModel.searchPlaceholder
        columnsDocumentView.columns = viewModel.columns(ShortcutsViewModel.columnCount)
        columnsDocumentView.emptyText = viewModel.emptyText
        needsLayout = true
        needsDisplay = true
    }

    private var closeControlsRect: CGRect {
        CGRect(x: 16, y: 16, width: 66, height: 20)
    }

    override func layout() {
        super.layout()
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let searchW: CGFloat = 220
        searchField.frame = isRTL
            ? CGRect(x: 14, y: 12, width: searchW, height: 28)
            : CGRect(x: max(220, rect.width - 14 - searchW), y: 12, width: searchW, height: 28)

        let bodyY: CGFloat = 52
        scrollView.frame = CGRect(x: 0, y: bodyY, width: rect.width, height: max(0, rect.height - bodyY))

        scrollView.fitDocument { columnsDocumentView.preferredHeight(forWidth: $0) }
    }

    override func mouseDown(with event: NSEvent) {
        onUserActivity?()
        let pt = convert(event.locationInWindow, from: nil)
        if !isInOwnWindow, closeControlsRect.contains(pt) {
            viewModel.store.closeAuxiliaryWindow("settings.shortcuts")
        }
    }

    override func scrollWheel(with event: NSEvent) {
        onUserActivity?()
        super.scrollWheel(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onUserActivity?()
        if !viewModel.searchText.isEmpty {
            viewModel.type("")
        } else {
            viewModel.store.closeAuxiliaryWindow("settings.shortcuts")
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let r = isInOwnWindow ? 0 : KeelMetrics.windowCornerRadius
        KeelDrawing.fillRoundedRect(rect, radius: r, color: theme.background)
        if !isInOwnWindow {
            KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 1.0, color: theme.line)
        }

        // Active window traffic lights (`19, 19`)
        let trafficColors = isInOwnWindow ? [] : [
            KeelTheme.srgb(0xF2, 0x5C, 0x54),
            KeelTheme.srgb(0xFC, 0xBE, 0x1D),
            KeelTheme.srgb(0x28, 0xC1, 0x3C)
        ]
        for (idx, dx) in ([19, 42, 65] as [CGFloat]).enumerated() where idx < trafficColors.count {
            KeelDrawing.fillRoundedRect(
                CGRect(x: dx, y: 19, width: 14, height: 14),
                radius: 7,
                color: trafficColors[idx]
            )
        }

        let isRTL = (theme.layoutDirection == .rightToLeft)
        let titleRect = isRTL
            ? CGRect(x: searchField.frame.maxX + 14, y: 16, width: max(0, rect.width - 92 - (searchField.frame.maxX + 14)), height: 20)
            : CGRect(x: 92, y: 16, width: max(0, searchField.frame.minX - 14 - 92), height: 20)
        KeelTypography.drawSingleLine(
            viewModel.title,
            in: titleRect,
            font: KeelTypography.font(.title3, emphasized: true, tabularDigits: false),
            color: theme.text,
            alignment: isRTL ? .right : .left
        )
    }
}

@MainActor
private final class ShortcutsColumnsDocumentView: KeelFlippedView, KeelThemeable {
    var columns: [[ShortcutCheatSheetGroup]] = [] {
        didSet { needsDisplay = true }
    }

    var emptyText: String = "" {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private let horizontalPadding: CGFloat = 20
    private let columnGap: CGFloat = 24
    private let groupTitleHeight: CGFloat = 24

    private func columnWidth(forTotalWidth totalWidth: CGFloat, colCount: Int) -> CGFloat {
        let count = max(1, colCount)
        let usable = max(120, totalWidth - horizontalPadding * 2 - columnGap * CGFloat(count - 1))
        return usable / CGFloat(count)
    }

    private func keycapWidth(for keys: String) -> CGFloat {
        let font = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        let w = KeelTypography.measureSingleLine(keys, font: font).width
        return max(18, ceil(w + 8))
    }

    private func rowHeight(row: ShortcutCheatSheetRow, colWidth: CGFloat) -> CGFloat {
        let capW = keycapWidth(for: row.keys)
        let descW = max(56, colWidth - capW - 8)
        let attrs = KeelTypography.attributes(style: .callout, color: theme.text, tabularDigits: false, lineBreakMode: .byWordWrapping)
        let textH = ceil((row.actionDescription as NSString).boundingRect(
            with: CGSize(width: descW, height: 80),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        ).height)
        return max(22, textH)
    }

    func preferredHeight(forWidth totalWidth: CGFloat) -> CGFloat {
        let nonEmptyCols = columns.filter { !$0.isEmpty }
        guard !nonEmptyCols.isEmpty else { return 200 }
        let colCount = ShortcutsViewModel.columnCount
        let colW = columnWidth(forTotalWidth: totalWidth, colCount: colCount)
        var maxH: CGFloat = 0
        for col in nonEmptyCols {
            var y: CGFloat = 4
            for group in col {
                y += groupTitleHeight
                for row in group.rows {
                    y += rowHeight(row: row, colWidth: colW)
                }
                y += 12
            }
            maxH = max(maxH, y + 16)
        }
        return maxH
    }

    /// Every line is drawn; VoiceOver reads what it does and its keys, column by column.
    override func accessibilityChildren() -> [Any]? {
        guard columns.contains(where: { !$0.isEmpty }) else {
            return [KeelChoiceElement.text(emptyText, rect: CGRect(x: 24, y: bounds.height * 0.42, width: bounds.width - 48, height: 24), in: self)]
        }
        let colW = columnWidth(forTotalWidth: bounds.width, colCount: ShortcutsViewModel.columnCount)
        var spoken: [KeelChoiceElement] = []
        for (index, groups) in columns.enumerated() where index < ShortcutsViewModel.columnCount {
            let x = horizontalPadding + CGFloat(index) * (colW + columnGap)
            var y: CGFloat = 4
            for group in groups {
                spoken.append(.text(group.title, rect: CGRect(x: x, y: y + 6, width: colW, height: 14), in: self))
                y += groupTitleHeight
                for row in group.rows {
                    let height = rowHeight(row: row, colWidth: colW)
                    spoken.append(.text(row.actionDescription, value: row.keys, rect: CGRect(x: x, y: y, width: colW, height: height), in: self))
                    y += height
                }
                y += 12
            }
        }
        return spoken
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let nonEmptyCols = columns.filter { !$0.isEmpty }
        if nonEmptyCols.isEmpty {
            KeelTypography.drawSingleLine(
                emptyText,
                in: CGRect(x: 24, y: rect.height * 0.42, width: max(0, rect.width - 48), height: 24),
                font: KeelTypography.font(.body, tabularDigits: false),
                color: theme.muted,
                alignment: .center
            )
            return
        }

        let colCount = ShortcutsViewModel.columnCount
        let colW = columnWidth(forTotalWidth: rect.width, colCount: colCount)
        let isRTL = (theme.layoutDirection == .rightToLeft)
        let headerFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        let capFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)

        for (colIdx, groups) in columns.enumerated() where colIdx < colCount {
            let colX: CGFloat = isRTL
                ? (rect.width - horizontalPadding - colW - CGFloat(colIdx) * (colW + columnGap))
                : (horizontalPadding + CGFloat(colIdx) * (colW + columnGap))
            var y: CGFloat = 4

            for group in groups {
                KeelTypography.drawSingleLine(
                    group.title,
                    in: CGRect(x: colX, y: y + 6, width: colW, height: 14),
                    font: headerFont,
                    color: theme.muted,
                    alignment: isRTL ? .right : .left
                )
                y += groupTitleHeight

                for row in group.rows {
                    let rH = rowHeight(row: row, colWidth: colW)
                    let capW = keycapWidth(for: row.keys)
                    let capH: CGFloat = 18
                    let capRect: CGRect
                    let descRect: CGRect

                    if isRTL {
                        capRect = CGRect(x: colX, y: y + (rH - capH) * 0.5, width: capW, height: capH)
                        descRect = CGRect(x: capRect.maxX + 8, y: y, width: max(0, colW - capW - 8), height: rH)
                    } else {
                        capRect = CGRect(x: colX + colW - capW, y: y + (rH - capH) * 0.5, width: capW, height: capH)
                        descRect = CGRect(x: colX, y: y, width: max(0, colW - capW - 8), height: rH)
                    }

                    KeelDrawing.fillRoundedRect(capRect, radius: 5, color: theme.controlSubtleFill)
                    KeelDrawing.strokeRoundedRect(
                        capRect.insetBy(dx: -0.25, dy: -0.25), radius: 5.25, lineWidth: 0.5, color: theme.text.withAlphaComponent(0.24)
                    )
                    KeelTypography.drawSingleLine(row.keys, in: capRect, font: capFont, color: theme.glassSecondaryInk, alignment: .center)

                    if rH <= 24 {
                        KeelTypography.drawSingleLine(
                            row.actionDescription,
                            in: CGRect(x: descRect.minX, y: y, width: descRect.width, height: rH),
                            font: KeelTypography.font(.callout, tabularDigits: false),
                            color: theme.text,
                            alignment: isRTL ? .right : .left
                        )
                    } else {
                        KeelTypography.drawWrapped(
                            row.actionDescription,
                            in: descRect,
                            style: .callout,
                            color: theme.text,
                            alignment: isRTL ? .right : .left
                        )
                    }
                    y += rH
                }
                y += 12
            }
        }
    }
}
