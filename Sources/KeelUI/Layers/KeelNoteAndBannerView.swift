import AppKit
import KeelCore

// MARK: - Inline Note Bar With Undo (`GLASS-KIT.md` R6, `RULES.md` Rule 17 No Toasts)

/// Semantic tone of an inline note bar (`note`, `note warn`, `note err`).
public enum KeelNoteTone: String, Sendable, Hashable, Codable, CaseIterable {
    case neutral
    case warning
    case error
}

/// Pure localized presentation value for `KeelNoteBarView` (`A13` item 5: zero hardcoded wording).
public struct KeelNoteBarModel: Sendable, Hashable {
    public let text: String
    public let tone: KeelNoteTone
    public let leadingSymbolName: String?
    public let undoTitle: String?
    public let actionTitle: String?
    public let dismissAccessibilityLabel: String
    public let showsDismissButton: Bool
    /// A hint that stands there by itself: its icon and its cross stay in the background. In a note that answers something the
    /// person did they have the colour of the words.
    public let isHint: Bool

    public init(
        text: String,
        tone: KeelNoteTone = .neutral,
        leadingSymbolName: String? = nil,
        undoTitle: String? = nil,
        actionTitle: String? = nil,
        dismissAccessibilityLabel: String,
        showsDismissButton: Bool = true,
        isHint: Bool = false
    ) {
        self.isHint = isHint
        self.text = text
        self.tone = tone
        self.leadingSymbolName = leadingSymbolName
        self.undoTitle = undoTitle
        self.actionTitle = actionTitle
        self.dismissAccessibilityLabel = dismissAccessibilityLabel
        self.showsDismissButton = showsDismissButton
    }
}

/// Persistent in-place feedback & Undo bar (`GLASS-KIT.md` R6, `portfolio-with-option-dark.png`, `sidebar-drag-refused-dark.png`, `A13` item 5).
public final class KeelNoteBarView: NSView, KeelThemeable {
    public var model: KeelNoteBarModel {
        didSet {
            // Another note is another offer and gets buttons of its own; the same note keeps those that may be pressed.
            if model != oldValue { rebuildControls() }
        }
    }

    public var theme: KeelTheme {
        didSet {
            undoButton?.theme = theme
            actionButton?.theme = theme
            dismissButton?.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onUndo: (() -> Void)?
    public var onAction: (() -> Void)?
    public var onDismiss: (() -> Void)?

    private var undoButton: KeelButton?
    private var actionButton: KeelButton?
    private var dismissButton: KeelIconButton?

    public init(
        model: KeelNoteBarModel,
        theme: KeelTheme = .default,
        onUndo: (() -> Void)? = nil,
        onAction: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.model = model
        self.theme = theme
        self.onUndo = onUndo
        self.onAction = onAction
        self.onDismiss = onDismiss
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        rebuildControls()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 320, height: Self.lineHeight)
    }

    private static let lineHeight: CGFloat = 28

    /// The height in which the whole text can be read: one line where there is room for it, as many as it needs in a narrow column.
    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        let room = textWidth(forWidth: width)
        guard room > 0, KeelTypography.measureSingleLine(model.text, font: KeelTypography.font(.callout)).width > room else {
            return Self.lineHeight
        }
        return max(Self.lineHeight, wrappedTextHeight(forWidth: room) + 10)
    }

    private func wrappedTextHeight(forWidth width: CGFloat) -> CGFloat {
        ceil((model.text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: KeelTypography.attributes(style: .callout, color: theme.text, lineBreakMode: .byWordWrapping)
        ).height)
    }

    private var textStartX: CGFloat {
        model.leadingSymbolName?.isEmpty == false ? 31 : 10
    }

    private func textWidth(forWidth width: CGFloat) -> CGFloat {
        max(0, trailingControlsStartX(forWidth: width) - textStartX)
    }

    private func rebuildControls() {
        undoButton?.removeFromSuperview()
        actionButton?.removeFromSuperview()
        dismissButton?.removeFromSuperview()
        undoButton = nil
        actionButton = nil
        dismissButton = nil

        if let actionTitle = model.actionTitle, !actionTitle.isEmpty {
            let btn = KeelButton(
                title: actionTitle,
                role: .plain,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onAction?() }
            )
            addSubview(btn)
            actionButton = btn
        }

        if let undoTitle = model.undoTitle, !undoTitle.isEmpty {
            let btn = KeelButton(
                title: undoTitle,
                role: .plain,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onUndo?() }
            )
            addSubview(btn)
            undoButton = btn
        }

        if model.showsDismissButton {
            let xBtn = KeelIconButton(
                symbolName: "xmark",
                accessibilityTitle: model.dismissAccessibilityLabel,
                sizeStyle: .compact20,
                isQuiet: model.isHint,
                theme: theme,
                onAction: { [weak self] in self?.onDismiss?() }
            )
            addSubview(xBtn)
            dismissButton = xBtn
        }

        setAccessibilityLabel(model.text)
        needsLayout = true
        needsDisplay = true
    }

    private static let gap: CGFloat = 8

    /// Where the room for the text ends: 8 before the first button.
    private func trailingControlsStartX(forWidth width: CGFloat) -> CGFloat {
        let buttons = [dismissButton, undoButton, actionButton].compactMap { $0 as NSView? }
        return buttons.reduce(width - 6) { $0 - $1.intrinsicContentSize.width - Self.gap }
    }

    override public func layout() {
        super.layout()
        var cursorX = bounds.width - 6
        let cy = bounds.height * 0.5

        if let dismissButton {
            let s = dismissButton.intrinsicContentSize
            cursorX -= s.width
            dismissButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= Self.gap
        }
        if let undoButton {
            let s = undoButton.intrinsicContentSize
            cursorX -= s.width
            undoButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= Self.gap
        }
        if let actionButton {
            let s = actionButton.intrinsicContentSize
            cursorX -= s.width
            actionButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        // The tone is in the ground; the words and the icon keep the colour of the page.
        let fill = switch model.tone {
        case .neutral: theme.sunk
        case .warning: theme.warningSoft
        case .error: theme.dangerSoft
        }
        KeelDrawing.fillRoundedRect(rect, radius: 7, color: fill)

        if let sym = model.leadingSymbolName, !sym.isEmpty {
            KeelDrawing.drawSymbol(
                named: sym, in: CGRect(x: 10, y: rect.midY - 6.5, width: 13, height: 13),
                pointSize: KeelDrawing.symbolPointSize(for: sym, box: 13) ?? 9.5, color: model.isHint ? theme.muted : theme.text
            )
        }

        let textRect = CGRect(x: textStartX, y: 0, width: textWidth(forWidth: rect.width), height: rect.height)
        if rect.height > Self.lineHeight {
            let height = min(rect.height, wrappedTextHeight(forWidth: textRect.width))
            KeelTypography.drawWrapped(
                model.text,
                in: CGRect(x: textRect.minX, y: (rect.height - height) * 0.5, width: textRect.width, height: height),
                style: .callout,
                color: theme.text
            )
            return
        }
        KeelTypography.drawSingleLine(
            model.text,
            in: textRect,
            font: KeelTypography.font(.callout),
            color: theme.text,
            alignment: .left
        )
    }
}

// MARK: - Persistent Connection Banner (`ConnectionBannerState`, `FEATURE-SPEC.md` §9.6)

/// Top-of-content opaque connection / Read-Only banner built directly from `KeelCore.ConnectionBannerState`.
public final class KeelBannerView: NSView, KeelThemeable {
    public var state: ConnectionBannerState {
        didSet {
            guard state != oldValue else { return }
            if case .lost(_, _, let title, let body, _, let reconnect, let settings) = state,
               case .lost(_, _, _, _, _, let oldReconnect, let oldSettings) = oldValue,
               reconnect == oldReconnect, settings == oldSettings {
                // The attempts are counted while somebody presses Reconnect Now.
                setAccessibilityLabel("\(title) \(body)")
                needsLayout = true
                needsDisplay = true
            } else {
                rebuildButtons()
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            primaryButton?.theme = theme
            secondaryButton?.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public var onReconnect: (() -> Void)?
    public var onOpenConnectionSettings: (() -> Void)?
    public var onDismiss: (() -> Void)?
    /// Takes the import back that the line tells of.
    public var onUndo: (() -> Void)?

    private var primaryButton: KeelButton?
    private var secondaryButton: KeelButton?

    public init(
        state: ConnectionBannerState,
        theme: KeelTheme = .default,
        onReconnect: (() -> Void)? = nil,
        onOpenConnectionSettings: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil
    ) {
        self.state = state
        self.theme = theme
        self.onReconnect = onReconnect
        self.onOpenConnectionSettings = onOpenConnectionSettings
        self.onDismiss = onDismiss
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        rebuildButtons()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }

    override public var intrinsicContentSize: NSSize {
        NSSize(width: 600, height: 36)
    }

    private func rebuildButtons() {
        primaryButton?.removeFromSuperview()
        secondaryButton?.removeFromSuperview()
        primaryButton = nil
        secondaryButton = nil

        switch state {
        case .lost(_, _, let title, let body, _, let reconnectTitle, let settingsTitle):
            let rec = KeelButton(
                title: reconnectTitle,
                role: .standard,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onReconnect?() }
            )
            let set = KeelButton(
                title: settingsTitle,
                role: .standard,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onOpenConnectionSettings?() }
            )
            // Without a title there is nothing to press: IBKR's servers come back by themselves, or a try is running (`A99`).
            if !reconnectTitle.isEmpty { addSubview(rec) }
            addSubview(set)
            primaryButton = reconnectTitle.isEmpty ? set : rec
            secondaryButton = reconnectTitle.isEmpty ? nil : set
            setAccessibilityLabel("\(title) \(body)")

        case .restored(_, _, let title, let body, let dismissTitle), .accountChanged(let title, let body, let dismissTitle):
            let dis = KeelButton(
                title: dismissTitle,
                role: .standard,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onDismiss?() }
            )
            addSubview(dis)
            primaryButton = dis
            setAccessibilityLabel("\(title) \(body)")

        case .anotherMac(let title, let body, _, let undoTitle, let dismissTitle):
            let dismiss = KeelButton(
                title: dismissTitle, role: .standard, size: .small, theme: theme, onAction: { [weak self] in self?.onDismiss?() }
            )
            addSubview(dismiss)
            if let undoTitle {
                let undo = KeelButton(
                    title: undoTitle, role: .standard, size: .small, theme: theme, onAction: { [weak self] in self?.onUndo?() }
                )
                addSubview(undo)
                (primaryButton, secondaryButton) = (undo, dismiss)
            } else {
                primaryButton = dismiss
            }
            setAccessibilityLabel("\(title) \(body)")

        case .viewOnly(let title, let body, let settingsTitle), .quotesPaused(let title, let body, let settingsTitle):
            let set = KeelButton(
                title: settingsTitle,
                role: .standard,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onOpenConnectionSettings?() }
            )
            addSubview(set)
            primaryButton = set
            setAccessibilityLabel("\(title) \(body)")
        }

        needsLayout = true
        needsDisplay = true
    }

    override public func layout() {
        super.layout()
        var cursorX = bounds.width - 10
        let cy = bounds.height * 0.5

        if let secondaryButton {
            let s = secondaryButton.intrinsicContentSize
            cursorX -= s.width
            secondaryButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= 8
        }
        if let primaryButton {
            let s = primaryButton.intrinsicContentSize
            cursorX -= s.width
            primaryButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
        }
        // In a narrow window the end of the sentence is cut: the tooltip has all of it (`A99`).
        let texts = shownTexts
        let whole = 38 + texts.enumerated().reduce(0) { sum, text in
            sum + 4 + KeelTypography.measureSingleLine(text.element, font: KeelTypography.font(.body, emphasized: text.offset == 0)).width
        }
        let words = whole - 4 > (primaryButton?.frame.minX ?? (bounds.width - 2)) - 8 ? texts.joined(separator: " ") : nil
        if toolTip != words { toolTip = words }
    }

    private var shownTexts: [String] {
        let texts: [String] = switch state {
        case .lost(_, _, let title, let body, let rest, _, _): [title, body, rest]
        case .restored(_, _, let title, let body, _), .accountChanged(let title, let body, _), .anotherMac(let title, let body, _, _, _),
             .viewOnly(let title, let body, _), .quotesPaused(let title, let body, _): [title, body]
        }
        return texts.filter { !$0.isEmpty }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let isWarn: Bool
        let symbol: String
        /// The title in bold, what it means, and what stands behind it in a softer colour.
        let title: String, body: String
        var rest = ""
        switch state {
        case .lost(_, _, let head, let text, let attempt, _, _):
            (isWarn, symbol, title, body, rest) = (true, "wifi.slash", head, text, attempt)
        case .restored(_, _, let head, let text, _):
            (isWarn, symbol, title, body) = (false, "checkmark", head, text)
        case .accountChanged(let head, let text, _):
            (isWarn, symbol, title, body) = (false, "info.circle", head, text)
        case .anotherMac(let head, let text, let isProblem, _, _):
            (isWarn, symbol, title, body) = (isProblem, isProblem ? "exclamationmark.triangle" : "checkmark", head, text)
        case .viewOnly(let head, let text, _):
            (isWarn, symbol, title, body) = (false, "lock.shield", head, text)
        case .quotesPaused(let head, let text, _):
            (isWarn, symbol, title, body) = (true, "pause.circle", head, text)
        }

        (isWarn ? theme.warningSoft : theme.accentSoft).setFill()
        rect.fill(using: .sourceOver)
        theme.line.setFill()
        CGRect(x: 0, y: rect.maxY - 1, width: rect.width, height: 1).fill(using: .sourceOver)

        KeelDrawing.drawSymbol(
            named: symbol, in: CGRect(x: 14, y: rect.midY - 8, width: 16, height: 16), pointSize: symbol == "wifi.slash" ? 11.2 : 12, weight: symbol == "wifi.slash" ? .light : .regular,
            color: isWarn ? theme.warning : theme.accentInk
        )

        let rightLimit = (primaryButton?.frame.minX ?? (rect.width - 2)) - 8
        let regular = KeelTypography.font(.body), bold = KeelTypography.font(.body, emphasized: true)
        var textX: CGFloat = 38
        for (text, font, color) in [(title, bold, theme.text), (body, regular, theme.text), (rest, regular, theme.muted)] where !text.isEmpty {
            let width = min(KeelTypography.measureSingleLine(text, font: font).width, max(0, rightLimit - textX))
            KeelTypography.drawSingleLine(
                text, in: CGRect(x: textX, y: 0, width: width, height: rect.height), font: font, color: color, alignment: .left
            )
            textX += width + 4
        }
    }
}
