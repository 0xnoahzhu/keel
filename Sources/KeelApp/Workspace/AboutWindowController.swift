import AppKit
import Foundation
import KeelCore
import KeelDomain
import KeelUI

/// `Keel › About Keel` auxiliary window (`320 × 300`;
/// `PLAN.md` A09, `settings.html` / `settings.css` `.sg-about`, `design/icon/`, `AboutViewModel`).
@MainActor
public final class AboutWindowController: NSWindowController {
    public static let preferredWindowSize = CGSize(
        width: AboutViewModel.width,
        height: AboutViewModel.height
    )

    public let store: KeelStore
    public let viewModel: AboutViewModel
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

    private let cardView: AboutWindowCardView
    private var observerToken: UUID?

    public init(store: KeelStore, version: String? = nil, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let resolvedVersion = version
            ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? "0.1"
        let vm = AboutViewModel(store: store, version: resolvedVersion)
        self.viewModel = vm
        var activeTheme = theme
        activeTheme.isWindowInactive = false
        let card = AboutWindowCardView(viewModel: vm, theme: activeTheme)
        self.cardView = card
        self.embeddedCardView = card
        super.init(window: nil)

        var lastAboutKey: (AccountNumber?, SupportedLanguage)?
        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.auxiliaryWindow("settings.about") != nil
        }, restsWithMainWindow: false) { [weak self] in
            guard let self else { return }
            let key = (self.store.shownAccount, self.store.localizer.language)
            if let prev = lastAboutKey, prev.0 == key.0, prev.1 == key.1 {
                return
            }
            lastAboutKey = key
            self.reloadFromViewModel()
        }
        card.reloadFromViewModel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func reloadFromViewModel() {
        store.viewModelBuildCount &+= 1
        cardView.reloadFromViewModel()
    }
}

@MainActor
private final class AboutWindowCardView: KeelFlippedView, KeelThemeable, AuxiliaryCard {
    let viewModel: AboutViewModel
    var isInOwnWindow = false { didSet { needsDisplay = true } }

    var theme: KeelTheme {
        didSet {
            if theme.isWindowInactive {
                var active = theme
                active.isWindowInactive = false
                theme = active
                return
            }
            needsDisplay = true
        }
    }

    var onUserActivity: (() -> Void)?

    private static let darkIconImage: NSImage? = loadBundledOrRepoIcon(named: "icon-dark-512")
    private static let lightIconImage: NSImage? = loadBundledOrRepoIcon(named: "icon-light-512")

    init(viewModel: AboutViewModel, theme: KeelTheme) {
        self.viewModel = viewModel
        self.theme = theme
        super.init(frame: CGRect(origin: .zero, size: AboutWindowController.preferredWindowSize))
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func reloadFromViewModel() {
        setAccessibilityLabel("\(viewModel.name) \(viewModel.versionText)")
        needsDisplay = true
    }

    /// The name and the version are the name of the card; the rest is drawn, and read here.
    override func accessibilityChildren() -> [Any]? {
        let text = [viewModel.text, viewModel.accountText ?? ""].filter { !$0.isEmpty }.joined(separator: " ")
        return [KeelChoiceElement.text(text, rect: CGRect(x: 24, y: 177, width: max(0, bounds.width - 48), height: 86), in: self)]
    }

    private var closeControlsRect: CGRect {
        CGRect(x: 16, y: 16, width: 66, height: 20)
    }

    override func mouseDown(with event: NSEvent) {
        onUserActivity?()
        let pt = convert(event.locationInWindow, from: nil)
        if !isInOwnWindow, closeControlsRect.contains(pt) {
            viewModel.store.closeAuxiliaryWindow("settings.about")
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

        // 1. Active traffic lights (`19, 19`)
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

        // 2. Centered `64 × 64` Keel app icon (`settings.css` `.sg-icon`)
        let iconRect = CGRect(x: (rect.width - 64) * 0.5, y: 53, width: 64, height: 64)
        drawAppIcon(in: iconRect)

        // 3. `Keel` title, version, description, and account badge (`DU0000000 · PAPER`)
        let innerX: CGFloat = 24
        let innerW = max(0, rect.width - 48)

        KeelTypography.drawSingleLine(
            viewModel.name,
            in: CGRect(x: innerX, y: 127, width: innerW, height: 22),
            font: KeelTypography.font(.title2, emphasized: true, tabularDigits: false),
            color: theme.text,
            alignment: .center
        )

        KeelTypography.drawSingleLine(
            viewModel.versionText,
            in: CGRect(x: innerX, y: 155, width: innerW, height: 16),
            font: KeelTypography.font(.body, tabularDigits: true),
            color: theme.muted,
            alignment: .center
        )

        let style = NSMutableParagraphStyle()
        style.alignment = .center
        (style.minimumLineHeight, style.maximumLineHeight) = (KeelTypography.lineHeight(16), KeelTypography.lineHeight(16))
        let words: [NSAttributedString.Key: Any] = [
            .font: KeelTypography.font(.callout, tabularDigits: false), .foregroundColor: theme.text, .paragraphStyle: style, .baselineOffset: 1
        ]
        let descH = PanelLook.height(of: viewModel.text, attributes: words, width: innerW)
        (viewModel.text as NSString).draw(
            with: CGRect(x: innerX, y: 177, width: innerW, height: descH), options: .usesLineFragmentOrigin, attributes: words
        )

        if let accountText = viewModel.accountText, !accountText.isEmpty {
            KeelTypography.drawSingleLine(
                accountText,
                in: CGRect(x: innerX, y: 177 + descH + 6, width: innerW, height: 16),
                font: KeelTypography.font(.callout, tabularDigits: true),
                color: theme.muted,
                alignment: .center
            )
        }
    }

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

    private static func loadBundledOrRepoIcon(named baseName: String) -> NSImage? {
        if let bundledURL = Bundle.main.url(forResource: baseName, withExtension: "png"),
           let img = NSImage(contentsOf: bundledURL) {
            return img
        }
        let relativeURL = URL(fileURLWithPath: "design/icon/\(baseName).png")
        if FileManager.default.fileExists(atPath: relativeURL.path),
           let img = NSImage(contentsOf: relativeURL) {
            return img
        }
        return nil
    }
}
