import AppKit
import Foundation
import KeelCore
import KeelDomain
import KeelUI

/// Programmatic AppKit view for `Settings › About` (`sample/about/parts/about.css`, `settings.html`, `A192`).
///
/// Renders:
/// 1. Top card: `56 × 56` Keel icon, `Keel`, `Version X.Y.Z`, the state in a line of its own, and the single glass action button.
///    Every state has the same places: nothing moves while one follows the other (`A208`).
/// 2. Optional unsent-order warning card (built & tested; shown only when `model.lostOrdersWarning != nil`).
/// 3. Optional `New in X.Y.Z` plain-text highlights card with neutral dot markers (omitted when empty).
/// 4. `All Versions on GitHub` external link row.
/// 5. Centered `© 2026 Keel` copyright line.
@MainActor
final class SettingsAboutView: KeelFlippedView, KeelThemeable, KeelChoiceSurface, SettingsSectionCard {
    private(set) var model: AboutPagePresentation
    let onPrimaryAction: () -> Void
    let onOpenAllVersions: () -> Void
    var onUserActivity: (() -> Void)?

    let actionButton: KeelButton
    let allVersionsLinkView: AboutExternalLinkRowView

    private(set) var iconLoadInvalidationCount: Int = 0
    private(set) var drawCount: Int = 0

    override var mouseDownCanMoveWindow: Bool { false }

    var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            let childTheme = theme.onChoiceSurface
            actionButton.theme = childTheme
            allVersionsLinkView.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    // MARK: - Shared Async App Icon Cache (`A138`)

    private enum IconLoadState {
        case idle
        case loading
        case loaded
    }

    private struct WeakViewRef {
        weak var view: SettingsAboutView?
    }

    private static var darkIconImage: NSImage?
    private static var lightIconImage: NSImage?
    private static var iconLoadState: IconLoadState = .idle
    private static var waitingViews: [WeakViewRef] = []
    private static var iconLoadGeneration: UInt64 = 0
    private static var testIconLoader: (@Sendable (String) async -> Data?)?
    private static var iconLoadTask: Task<Void, Never>?

    static func resetIconCacheForTests(loader: (@Sendable (String) async -> Data?)? = nil) {
        iconLoadGeneration &+= 1
        iconLoadTask?.cancel()
        iconLoadTask = nil
        darkIconImage = nil
        lightIconImage = nil
        iconLoadState = .idle
        waitingViews.removeAll()
        testIconLoader = loader
    }

    static func waitForIconLoadForTests() async {
        await iconLoadTask?.value
    }

    private func registerWaitingView() {
        Self.waitingViews.removeAll { $0.view == nil }
        if !Self.waitingViews.contains(where: { $0.view === self }) {
            Self.waitingViews.append(WeakViewRef(view: self))
        }
    }

    private func ensureIconsLoaded() {
        if OffscreenRenderer.isRenderingOffscreen && Self.iconLoadState == .idle && Self.testIconLoader == nil {
            Self.iconLoadState = .loaded
            Self.darkIconImage = Self.loadBundledOrRepoIcon(named: "icon-dark-512")
            Self.lightIconImage = Self.loadBundledOrRepoIcon(named: "icon-light-512")
            return
        }
        switch Self.iconLoadState {
        case .loaded:
            return
        case .loading:
            registerWaitingView()
            return
        case .idle:
            Self.iconLoadState = .loading
            registerWaitingView()
            let generation = Self.iconLoadGeneration
            let customLoader = Self.testIconLoader
            Self.iconLoadTask = Task { @MainActor in
                let (darkData, lightData): (Data?, Data?)
                if let customLoader {
                    darkData = await customLoader("icon-dark-512")
                    lightData = await customLoader("icon-light-512")
                } else {
                    (darkData, lightData) = await Task.detached(priority: .utility) {
                        (
                            Self.loadBundledOrRepoIconData(named: "icon-dark-512"),
                            Self.loadBundledOrRepoIconData(named: "icon-light-512")
                        )
                    }.value
                }
                guard Self.iconLoadGeneration == generation else { return }
                if let darkData { Self.darkIconImage = NSImage(data: darkData) }
                if let lightData { Self.lightIconImage = NSImage(data: lightData) }
                Self.iconLoadState = .loaded
                Self.iconLoadTask = nil
                let waiting = Self.waitingViews
                Self.waitingViews.removeAll()
                for ref in waiting {
                    if let view = ref.view {
                        view.iconLoadInvalidationCount += 1
                        view.needsDisplay = true
                    }
                }
            }
        }
    }

    // MARK: - Init & Update

    init(
        model: AboutPagePresentation,
        theme: KeelTheme,
        onPrimaryAction: @escaping () -> Void,
        onOpenAllVersions: @escaping () -> Void
    ) {
        self.model = model
        self.theme = theme
        self.onPrimaryAction = onPrimaryAction
        self.onOpenAllVersions = onOpenAllVersions

        let childTheme = theme.onChoiceSurface
        self.actionButton = KeelButton(
            title: model.buttonTitle,
            role: model.isButtonPrimary ? .primary : .standard,
            size: .medium,
            isEnabled: model.isButtonEnabled,
            theme: childTheme
        )
        self.allVersionsLinkView = AboutExternalLinkRowView(
            title: model.allVersionsTitle,
            theme: theme
        )
        super.init(frame: .zero)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        actionButton.onAction = { [weak self] in
            self?.onUserActivity?()
            self?.onPrimaryAction()
        }
        allVersionsLinkView.onPress = { [weak self] in
            self?.onUserActivity?()
            self?.onOpenAllVersions()
        }
        addSubview(actionButton)
        addSubview(allVersionsLinkView)
        apply(model)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func apply(_ next: AboutPagePresentation) {
        model = next
        actionButton.title = next.buttonTitle
        actionButton.role = next.isButtonPrimary ? .primary : .standard
        actionButton.isEnabled = next.isButtonEnabled
        allVersionsLinkView.title = next.allVersionsTitle
        setAccessibilityLabel(["\(next.appName) \(next.versionText)", next.statusText].compactMap(\.self).spokenList())
        if buttonRoom.titles != next.buttonRoom {
            let widths = next.buttonRoom.map { KeelButton(title: $0, role: .primary, size: .medium, theme: theme.onChoiceSurface).intrinsicContentSize.width }
            buttonRoom = (next.buttonRoom, widths.max() ?? 0)
        }
        needsLayout = true
        needsDisplay = true
    }

    // MARK: - Layout Calculation

    /// The words the button can have, and the room for the widest of them.
    private var buttonRoom: (titles: [String], width: CGFloat) = ([], 0)

    struct Metrics {
        var topBox: CGRect
        var iconRect: CGRect
        var titleRect: CGRect
        var versionRect: CGRect
        var statusRect: CGRect
        var buttonRect: CGRect
        var lostBox: CGRect?
        var lostIconRect: CGRect?
        var lostTextRect: CGRect?
        var notesTitleRect: CGRect?
        var notesBox: CGRect?
        var noteRows: [(rowRect: CGRect, dotRect: CGRect, textRect: CGRect)]
        var linkBox: CGRect
        var copyrightRect: CGRect
        var totalHeight: CGFloat
    }

    private var nameFont: NSFont {
        KeelTypography.systemFont(ofSize: 16, weight: .semibold, tabularDigits: false)
    }

    private var versionFont: NSFont {
        KeelTypography.font(.body, tabularDigits: true)
    }

    private var sectionHeaderFont: NSFont {
        KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
    }

    private var copyrightFont: NSFont {
        KeelTypography.font(.callout, tabularDigits: false)
    }

    private func versionAttributes() -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let lh = KeelTypography.lineHeight(17)
        style.minimumLineHeight = lh
        style.maximumLineHeight = lh
        return [
            .font: versionFont,
            .foregroundColor: theme.muted,
            .paragraphStyle: style,
            .baselineOffset: 1
        ]
    }

    private func noteAttributes() -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let lh = KeelTypography.lineHeight(18)
        style.minimumLineHeight = lh
        style.maximumLineHeight = lh
        return [
            .font: KeelTypography.font(.body, tabularDigits: false),
            .foregroundColor: theme.text,
            .paragraphStyle: style,
            .baselineOffset: 1
        ]
    }

    func computeMetrics(forWidth width: CGFloat) -> Metrics {
        let w = max(280, width)
        var y: CGFloat = 0

        // 1. Top box (`ab-top`: padding 14 14 14 12, icon 56x56, gap 14)
        let btnSize = actionButton.intrinsicContentSize
        let textX: CGFloat = 12 + 56 + 14
        let sideBySideTextW = w - 14 - max(btnSize.width, buttonRoom.width) - 14 - textX
        let titleH = max(20, ceil(KeelTypography.lineHeight(20)))
        let verAttrs = versionAttributes()
        let topBox: CGRect
        let iconRect: CGRect
        let titleRect: CGRect
        let versionRect: CGRect
        let statusRect: CGRect
        let versionH = max(17, ceil(KeelTypography.lineHeight(17)))
        func statusHeight(_ width: CGFloat) -> CGFloat {
            model.statusRoom.map { PanelLook.height(of: Self.withWholeTimes($0), attributes: verAttrs, width: width) }.reduce(versionH, max)
        }
        let buttonRect: CGRect
        if sideBySideTextW >= 120 {
            let textW = sideBySideTextW
            let statusH = statusHeight(textW)
            // The three lines stand in the middle, beside the icon and the button; a longer state goes on below them.
            let textBlockH = titleH + 2 + versionH * 2
            let topH = max(84, textBlockH + 2 * max(14, statusH - versionH + 10))
            topBox = CGRect(x: 0, y: y, width: w, height: topH)
            iconRect = CGRect(x: 12, y: topBox.midY - 28, width: 56, height: 56)
            let textTop = topBox.minY + floor((topBox.height - textBlockH) * 0.5)
            titleRect = CGRect(x: textX, y: textTop, width: textW, height: titleH)
            versionRect = CGRect(x: textX, y: titleRect.maxY + 2, width: textW, height: versionH)
            statusRect = CGRect(x: textX, y: versionRect.maxY, width: textW, height: statusH)
            buttonRect = CGRect(
                x: w - 14 - btnSize.width,
                y: topBox.midY - btnSize.height * 0.5,
                width: btnSize.width,
                height: btnSize.height
            )
        } else {
            // Narrow card: let the version/status wrap across the full width and place the button cleanly underneath.
            let textW = max(80, w - textX - 14)
            let statusH = statusHeight(textW)
            let textBlockH = titleH + 2 + versionH * 2
            let upperRowH = max(56, textBlockH)
            let upperTop = y + 14
            iconRect = CGRect(x: 12, y: upperTop + floor((upperRowH - 56) * 0.5), width: 56, height: 56)
            let textTop = upperTop + floor((upperRowH - textBlockH) * 0.5)
            titleRect = CGRect(x: textX, y: textTop, width: textW, height: titleH)
            versionRect = CGRect(x: textX, y: titleRect.maxY + 2, width: textW, height: versionH)
            statusRect = CGRect(x: textX, y: versionRect.maxY, width: textW, height: statusH)
            let buttonY = upperTop + upperRowH + (statusH - versionH) + 10
            buttonRect = CGRect(
                x: max(14, w - 14 - btnSize.width),
                y: buttonY,
                width: btnSize.width,
                height: btnSize.height
            )
            topBox = CGRect(x: 0, y: y, width: w, height: (buttonRect.maxY + 14) - y)
        }
        y = topBox.maxY

        // 2. Optional lost-orders warning box (`ab-lost`, built & tested; nil in A192)
        var lostBox: CGRect?
        var lostIconRect: CGRect?
        var lostTextRect: CGRect?
        let nAttrs = noteAttributes()
        let lineH = KeelTypography.lineHeight(18)
        if let warning = model.lostOrdersWarning, !warning.isEmpty {
            y += 10
            let rowTextX: CGFloat = 14 + 14 + 12
            let rowTextW = max(80, w - rowTextX - 14)
            let warnTextH = max(lineH, PanelLook.height(of: warning, attributes: nAttrs, width: rowTextW))
            let rowH = max(32, warnTextH + 12)
            let box = CGRect(x: 0, y: y, width: w, height: rowH + 12)
            let textY = box.minY + 6 + floor((rowH - warnTextH) * 0.5)
            lostBox = box
            lostIconRect = CGRect(x: 14, y: textY + floor((lineH - 14) * 0.5), width: 14, height: 14)
            lostTextRect = CGRect(x: rowTextX, y: textY, width: rowTextW, height: warnTextH)
            y = box.maxY
        }

        // 3. Optional release notes (`New in X.Y.Z` + `ab-news`)
        var notesTitleRect: CGRect?
        var notesBox: CGRect?
        var noteRows: [(rowRect: CGRect, dotRect: CGRect, textRect: CGRect)] = []
        if model.releaseNotesTitle != nil, !model.releaseNotes.isEmpty {
            y += 10
            notesTitleRect = CGRect(x: 0, y: y, width: w, height: 14)
            y += 20

            let boxStartY = y
            var rowY = boxStartY + 6
            let rowTextX: CGFloat = 14 + 14 + 12
            let rowTextW = max(80, w - rowTextX - 14)
            for item in model.releaseNotes {
                let itemH = max(lineH, PanelLook.height(of: item, attributes: nAttrs, width: rowTextW))
                let rowH = max(32, itemH + 12)
                let rowRect = CGRect(x: 0, y: rowY, width: w, height: rowH)
                let textY = rowY + floor((rowH - itemH) * 0.5)
                let dotDiameter: CGFloat = 5
                let dotRect = CGRect(
                    x: 14 + (14 - dotDiameter) * 0.5,
                    y: textY + floor((lineH - dotDiameter) * 0.5),
                    width: dotDiameter,
                    height: dotDiameter
                )
                let textRect = CGRect(x: rowTextX, y: textY, width: rowTextW, height: itemH)
                noteRows.append((rowRect, dotRect, textRect))
                rowY += rowH
            }
            let boxH = (rowY - boxStartY) + 6
            notesBox = CGRect(x: 0, y: boxStartY, width: w, height: boxH)
            y = boxStartY + boxH
        }

        // 4. `All Versions on GitHub` link box (`ab-web`)
        y += 10
        let linkH = allVersionsLinkView.preferredHeight(forWidth: w)
        let linkBox = CGRect(x: 0, y: y, width: w, height: linkH)
        y = linkBox.maxY

        // 5. Copyright (`ab-c`: margin 14 0 18, centered 12 pt)
        y += 14
        let copyrightH = max(16, ceil(KeelTypography.lineHeight(16)))
        let copyrightRect = CGRect(x: 0, y: y, width: w, height: copyrightH)
        y = copyrightRect.maxY + 18

        return Metrics(
            topBox: topBox,
            iconRect: iconRect,
            titleRect: titleRect,
            versionRect: versionRect,
            statusRect: statusRect,
            buttonRect: buttonRect,
            lostBox: lostBox,
            lostIconRect: lostIconRect,
            lostTextRect: lostTextRect,
            notesTitleRect: notesTitleRect,
            notesBox: notesBox,
            noteRows: noteRows,
            linkBox: linkBox,
            copyrightRect: copyrightRect,
            totalHeight: y
        )
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        computeMetrics(forWidth: width).totalHeight
    }

    override func layout() {
        super.layout()
        let m = computeMetrics(forWidth: bounds.width)
        actionButton.frame = m.buttonRect
        allVersionsLinkView.frame = m.linkBox
    }

    // MARK: - Drawing

    /// `Dec 3`, `10:01 PM` and `18.4 MB` never stand on two lines.
    static func withWholeTimes(_ text: String) -> String {
        text.replacing(#/\b([A-Z][a-z]{2}) (\d)/#) { "\($0.1)\u{00A0}\($0.2)" }
            .replacing(#/(\d) (AM|PM|KB|MB|GB)\b/#) { "\($0.1)\u{00A0}\($0.2)" }
    }

    override func draw(_ dirtyRect: NSRect) {
        drawCount += 1
        guard bounds.width > 0, bounds.height > 0 else { return }
        let m = computeMetrics(forWidth: bounds.width)

        // 1. Top card
        PanelLook.drawBox(m.topBox, theme: theme)
        drawAppIcon(in: m.iconRect)
        KeelTypography.drawSingleLine(
            model.appName,
            in: m.titleRect,
            font: nameFont,
            color: theme.text,
            alignment: .left
        )
        let verAttrs = versionAttributes()
        KeelTypography.drawSingleLine(model.versionText, in: m.versionRect, font: versionFont, color: theme.muted, alignment: .left)
        if let status = model.statusText {
            let whole = Self.withWholeTimes(status)
            DrawnTextRecorder.note(DrawnText(
                text: status,
                availableSize: m.statusRect.size,
                neededSize: CGSize(width: m.statusRect.width, height: PanelLook.height(of: whole, attributes: verAttrs, width: m.statusRect.width)),
                isWrapped: true
            ))
            (whole as NSString).draw(with: m.statusRect, options: .usesLineFragmentOrigin, attributes: verAttrs)
        }

        // 2. Optional lost-orders warning box
        if let warning = model.lostOrdersWarning,
           let lostBox = m.lostBox,
           let lostIcon = m.lostIconRect,
           let lostText = m.lostTextRect {
            PanelLook.drawBox(lostBox, theme: theme)
            KeelDrawing.drawSymbol(
                named: KeelDrawing.pencilSymbolName,
                in: lostIcon,
                pointSize: 14,
                weight: .regular,
                color: theme.text.withAlphaComponent(0.75)
            )
            let attrs = noteAttributes()
            let needed = PanelLook.height(of: warning, attributes: attrs, width: lostText.width)
            DrawnTextRecorder.note(DrawnText(
                text: warning,
                availableSize: lostText.size,
                neededSize: CGSize(width: lostText.width, height: needed),
                isWrapped: true
            ))
            (warning as NSString).draw(with: lostText, options: .usesLineFragmentOrigin, attributes: attrs)
        }

        // 3. Optional release highlights card (neutral dot markers, plain text only)
        if let title = model.releaseNotesTitle,
           let titleRect = m.notesTitleRect,
           let notesBox = m.notesBox {
            KeelTypography.drawSingleLine(
                title,
                in: titleRect,
                font: sectionHeaderFont,
                color: theme.muted,
                alignment: .left
            )
            PanelLook.drawBox(notesBox, theme: theme)
            let attrs = noteAttributes()
            for (item, row) in zip(model.releaseNotes, m.noteRows) {
                theme.muted.setFill()
                NSBezierPath(ovalIn: row.dotRect).fill()
                let needed = PanelLook.height(of: item, attributes: attrs, width: row.textRect.width)
                DrawnTextRecorder.note(DrawnText(
                    text: item,
                    availableSize: row.textRect.size,
                    neededSize: CGSize(width: row.textRect.width, height: needed),
                    isWrapped: true
                ))
                (item as NSString).draw(with: row.textRect, options: .usesLineFragmentOrigin, attributes: attrs)
            }
        }

        // 5. Copyright
        KeelTypography.drawSingleLine(
            model.copyrightText,
            in: m.copyrightRect,
            font: copyrightFont,
            color: theme.muted,
            alignment: .center
        )
    }

    // MARK: - Accessibility

    override func accessibilityChildren() -> [Any]? {
        let m = computeMetrics(forWidth: bounds.width)
        var elements: [Any] = [
            KeelChoiceElement.text(model.iconAccessibilityLabel, rect: m.iconRect, in: self),
            KeelChoiceElement.text(model.appName, rect: m.titleRect, in: self),
            KeelChoiceElement.text(model.versionText, rect: m.versionRect, in: self)
        ]
        if let status = model.statusText { elements.append(KeelChoiceElement.text(status, rect: m.statusRect, in: self)) }
        if let warning = model.lostOrdersWarning, let rect = m.lostTextRect {
            elements.append(KeelChoiceElement.text(warning, rect: rect, in: self))
        }
        if let notesTitle = model.releaseNotesTitle, let titleRect = m.notesTitleRect {
            elements.append(KeelChoiceElement.text(notesTitle, rect: titleRect, in: self))
            for (item, row) in zip(model.releaseNotes, m.noteRows) {
                elements.append(KeelChoiceElement.text(item, rect: row.textRect, in: self))
            }
        }
        elements.append(KeelChoiceElement.text(model.copyrightText, rect: m.copyrightRect, in: self))
        elements.append(contentsOf: NSAccessibility.unignoredChildren(from: [actionButton, allVersionsLinkView]))
        return elements
    }

    // MARK: - App Icon Drawing

    private var isDarkAppearance: Bool {
        let match = effectiveAppearance.bestMatch(from: [
            .accessibilityHighContrastDarkAqua,
            .darkAqua,
            .accessibilityHighContrastAqua,
            .aqua
        ])
        return match == .darkAqua || match == .accessibilityHighContrastDarkAqua
    }

    private func drawAppIcon(in rect: CGRect) {
        ensureIconsLoaded()
        // While bundled icons load on a background thread, leave the icon box blank instead of flashing the stand-in (`A138`).
        guard Self.iconLoadState == .loaded else { return }
        let candidate = isDarkAppearance ? Self.darkIconImage : Self.lightIconImage
        if let image = candidate ?? Self.darkIconImage {
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
            return
        }
        // Zero-file Core Graphics vector fallback directly from `design/icon/icon-layers.svg` (`1024 × 1024` coordinate space)
        let scale = rect.width / 1024.0
        func map(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: rect.minX + x * scale, y: rect.minY + y * scale, width: w * scale, height: h * scale)
        }
        let tileFill = isDarkAppearance ? KeelTheme.srgb(0x16, 0x16, 0x1C) : KeelTheme.srgb(0xF4, 0xF6, 0xF4)
        let tileRect = map(165, 165, 694, 694)
        KeelDrawing.fillRoundedRect(tileRect, radius: 155 * scale, color: tileFill)
        KeelDrawing.strokeRoundedRect(tileRect, radius: 155 * scale, lineWidth: 1.0, color: theme.line)

        let greyCandleColor = isDarkAppearance ? KeelTheme.srgb(0x77, 0x7A, 0x80) : KeelTheme.srgb(0xA3, 0xA5, 0xA8)
        let blueCandleColor = isDarkAppearance ? KeelTheme.srgb(0x82, 0xA8, 0xDF) : KeelTheme.srgb(0x3D, 0x69, 0xA4)

        let greyParts: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (280.52, 476.6, 31.6, 284.2, 15.8),
            (244.57, 544.7, 103.5, 147.6, 20.6),
            (424.18, 354.8, 31.6, 350.3, 15.8),
            (388.23, 422.9, 103.5, 213.7, 20.6),
            (567.83, 380.7, 31.6, 276.05, 15.8),
            (531.88, 448.8, 103.5, 139.45, 20.6)
        ]
        for (x, y, w, h, rx) in greyParts {
            KeelDrawing.fillRoundedRect(map(x, y, w, h), radius: rx * scale, color: greyCandleColor)
        }
        KeelDrawing.fillRoundedRect(map(711.48, 263.6, 31.6, 370.6), radius: 15.8 * scale, color: blueCandleColor)
        KeelDrawing.fillRoundedRect(map(675.52, 331.7, 103.5, 234), radius: 20.6 * scale, color: blueCandleColor)
    }

    private nonisolated static func loadBundledOrRepoIconData(named baseName: String) -> Data? {
        if let bundledURL = Bundle.main.url(forResource: baseName, withExtension: "png"),
           let data = try? Data(contentsOf: bundledURL) {
            return data
        }
        let relativeURL = URL(fileURLWithPath: "design/icon/\(baseName).png")
        if FileManager.default.fileExists(atPath: relativeURL.path),
           let data = try? Data(contentsOf: relativeURL) {
            return data
        }
        return nil
    }

    private static func loadBundledOrRepoIcon(named baseName: String) -> NSImage? {
        loadBundledOrRepoIconData(named: baseName).flatMap(NSImage.init(data:))
    }
}

// MARK: - `All Versions on GitHub` External Link Row

/// Clickable, keyboard-focusable link row (`gbox` > `.ab-h`) opening GitHub releases in the browser (`A192`).
@MainActor
final class AboutExternalLinkRowView: KeelFlippedView, KeelThemeable {
    var title: String {
        didSet {
            setAccessibilityLabel(title)
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onPress: (() -> Void)?

    private var isHovered = false { didSet { if isHovered != oldValue { needsDisplay = true } } }
    private var isPressed = false { didSet { if isPressed != oldValue { needsDisplay = true } } }
    private var trackingAreaRef: NSTrackingArea?

    override var acceptsFirstResponder: Bool { !isBeingClicked }
    override var mouseDownCanMoveWindow: Bool { false }

    init(title: String, theme: KeelTheme) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.link)
        setAccessibilityLabel(title)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            self.isPressed = false
            if clearHover { self.isHovered = false }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let textW = max(80, width - 14 - 14 - 14 - 8)
        let attrs = KeelTypography.attributes(style: .body, color: theme.text, tabularDigits: false, lineBreakMode: .byWordWrapping)
        let textH = max(18, PanelLook.height(of: title, attributes: attrs, width: textW))
        return max(38, textH + 16)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) {
        isHovered = false
        isPressed = false
    }

    override func mouseDown(with event: NSEvent) {
        isPressed = true
    }

    override func mouseUp(with event: NSEvent) {
        let wasPressed = isPressed
        isPressed = false
        let pt = convert(event.locationInWindow, from: nil)
        if wasPressed && bounds.contains(pt) {
            onPress?()
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 || event.keyCode == 49 { // Return / Enter / Space
            onPress?()
            return
        }
        super.keyDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        needsDisplay = true
        return super.resignFirstResponder()
    }

    override func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        PanelLook.drawBox(bounds, theme: theme)
        if isPressed {
            KeelDrawing.fillRoundedRect(bounds, radius: PanelLook.boxRadius, color: theme.selectedRowOverlay)
        } else if isHovered {
            KeelDrawing.fillRoundedRect(bounds, radius: PanelLook.boxRadius, color: theme.hoverOverlay)
        }
        if window?.firstResponder === self {
            KeelDrawing.drawInnerFocusRing(bounds.insetBy(dx: 1, dy: 1), radius: PanelLook.boxRadius - 1, color: theme.focusRing)
        }

        let iconSize: CGFloat = 14
        let iconRect = CGRect(x: bounds.width - 14 - iconSize, y: (bounds.height - iconSize) * 0.5, width: iconSize, height: iconSize)
        let textRect = CGRect(x: 14, y: 0, width: max(0, iconRect.minX - 8 - 14), height: bounds.height)
        KeelTypography.drawSingleLine(
            title,
            in: textRect,
            font: KeelTypography.font(.body, tabularDigits: false),
            color: theme.text,
            alignment: .left
        )
        drawExternalLinkIcon(in: iconRect, color: theme.muted)
    }

    /// Draws the crisp box-with-arrow external link glyph (`k-external` in `about-dark.png` / `about-light.png`).
    private func drawExternalLinkIcon(in rect: CGRect, color: NSColor) {
        let scale = min(rect.width, rect.height) / 14.0
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + x * scale, y: rect.minY + y * scale)
        }
        let path = NSBezierPath()
        path.lineWidth = 1.3 * scale
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        // Open rounded square (bottom-left)
        path.move(to: at(6.2, 3.0))
        path.line(to: at(3.5, 3.0))
        path.curve(to: at(2.0, 4.5), controlPoint1: at(2.67, 3.0), controlPoint2: at(2.0, 3.67))
        path.line(to: at(2.0, 10.5))
        path.curve(to: at(3.5, 12.0), controlPoint1: at(2.0, 11.33), controlPoint2: at(2.67, 12.0))
        path.line(to: at(9.5, 12.0))
        path.curve(to: at(11.0, 10.5), controlPoint1: at(10.33, 12.0), controlPoint2: at(11.0, 11.33))
        path.line(to: at(11.0, 7.8))
        // Arrow pointing up-right
        path.move(to: at(8.2, 2.0))
        path.line(to: at(12.0, 2.0))
        path.line(to: at(12.0, 5.8))
        path.move(to: at(12.0, 2.0))
        path.line(to: at(6.6, 7.4))
        color.setStroke()
        path.stroke()
    }
}
