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

    public init(
        text: String,
        tone: KeelNoteTone = .neutral,
        leadingSymbolName: String? = nil,
        undoTitle: String? = nil,
        actionTitle: String? = nil,
        dismissAccessibilityLabel: String,
        showsDismissButton: Bool = true
    ) {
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
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
        model.leadingSymbolName?.isEmpty == false ? 27 : 10
    }

    private func textWidth(forWidth width: CGFloat) -> CGFloat {
        max(0, trailingControlsStartX(forWidth: width) - 6 - textStartX)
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

    private func trailingControlsStartX(forWidth width: CGFloat) -> CGFloat {
        var cursorX = width - 6
        if let dismissButton {
            cursorX -= dismissButton.intrinsicContentSize.width + 4
        }
        if let undoButton {
            cursorX -= undoButton.intrinsicContentSize.width + 4
        }
        if let actionButton {
            cursorX -= actionButton.intrinsicContentSize.width + 4
        }
        return cursorX
    }

    override public func layout() {
        super.layout()
        var cursorX = bounds.width - 6
        let cy = bounds.height * 0.5

        if let dismissButton {
            let s = dismissButton.intrinsicContentSize
            cursorX -= s.width
            dismissButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= 4
        }
        if let undoButton {
            let s = undoButton.intrinsicContentSize
            cursorX -= s.width
            undoButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= 4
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

        let fill: NSColor
        let border: NSColor
        let textFg: NSColor
        switch model.tone {
        case .neutral:
            fill = theme.sunk
            border = theme.line
            textFg = theme.text
        case .warning:
            fill = theme.warningSoft
            border = theme.warning.withAlphaComponent(0.55)
            textFg = theme.warning
        case .error:
            fill = theme.dangerSoft
            border = theme.danger.withAlphaComponent(0.55)
            textFg = theme.danger
        }

        KeelDrawing.fillRoundedRect(rect, radius: 7, color: fill)
        KeelDrawing.strokeRoundedRect(rect, radius: 7, lineWidth: 0.75, color: border)

        if let sym = model.leadingSymbolName, !sym.isEmpty {
            let iconBox = CGRect(x: 9, y: rect.midY - 6.5, width: 13, height: 13)
            let iconFg = model.tone == .neutral ? theme.muted : textFg
            KeelDrawing.drawSymbol(named: sym, in: iconBox, pointSize: 12, color: iconFg)
        }

        let textRect = CGRect(x: textStartX, y: 0, width: textWidth(forWidth: rect.width), height: rect.height)
        if rect.height > Self.lineHeight {
            let height = min(rect.height, wrappedTextHeight(forWidth: textRect.width))
            KeelTypography.drawWrapped(
                model.text,
                in: CGRect(x: textRect.minX, y: (rect.height - height) * 0.5, width: textRect.width, height: height),
                style: .callout,
                color: textFg
            )
            return
        }
        KeelTypography.drawSingleLine(
            model.text,
            in: textRect,
            font: KeelTypography.font(.callout),
            color: textFg,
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
                needsDisplay = true
            } else {
                rebuildButtons()
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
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
        NSSize(width: 600, height: 34)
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
                role: .plain,
                size: .small,
                theme: theme,
                onAction: { [weak self] in self?.onOpenConnectionSettings?() }
            )
            addSubview(rec)
            addSubview(set)
            primaryButton = rec
            secondaryButton = set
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

        case .viewOnly(let title, let body, let settingsTitle):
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
            cursorX -= 6
        }
        if let primaryButton {
            let s = primaryButton.intrinsicContentSize
            cursorX -= s.width
            primaryButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let isWarn: Bool
        let symbol: String
        let lineText: String
        /// Drawn in bold before the line.
        var lead = ""
        switch state {
        case .lost(_, _, let title, let body, let attemptSub, _, _):
            isWarn = true
            symbol = "wifi.slash"
            lineText = "\(title) \(body) \(attemptSub)"
        case .restored(_, _, let title, let body, _):
            isWarn = false
            symbol = "info.circle"
            lineText = "\(title) \(body)"
        case .accountChanged(let title, let body, _):
            isWarn = false
            symbol = "checkmark"
            lead = title
            lineText = body
        case .anotherMac(let title, let body, let isProblem, _, _):
            isWarn = isProblem
            symbol = isProblem ? "exclamationmark.triangle" : "checkmark"
            lead = title
            lineText = body
        case .viewOnly(let title, let body, _):
            isWarn = false
            symbol = "lock.shield"
            lineText = "\(title) \(body)"
        }

        let fill = isWarn ? theme.warningSoft : theme.accentSoft
        fill.setFill()
        rect.fill()

        let bottomLine = NSBezierPath()
        bottomLine.lineWidth = 1.0
        bottomLine.move(to: CGPoint(x: 0, y: rect.maxY - 0.5))
        bottomLine.line(to: CGPoint(x: rect.maxX, y: rect.maxY - 0.5))
        (isWarn ? theme.warning.withAlphaComponent(0.45) : theme.line).setStroke()
        bottomLine.stroke()

        let iconFg = isWarn ? theme.warning : theme.accent
        KeelDrawing.drawSymbol(named: symbol, in: CGRect(x: 12, y: rect.midY - 7, width: 14, height: 14), pointSize: 13, color: iconFg)

        let rightLimit = (primaryButton?.frame.minX ?? (rect.width - 12)) - 10
        var textX: CGFloat = 32
        if !lead.isEmpty {
            let font = KeelTypography.font(.callout, emphasized: true)
            let width = min(KeelTypography.measureSingleLine(lead, font: font).width, max(0, rightLimit - textX))
            KeelTypography.drawSingleLine(
                lead, in: CGRect(x: textX, y: 0, width: width, height: rect.height), font: font, color: theme.text, alignment: .left
            )
            textX += width + 5
        }
        let textRect = CGRect(x: textX, y: 0, width: max(0, rightLimit - textX), height: rect.height)
        KeelTypography.drawSingleLine(
            lineText,
            in: textRect,
            font: KeelTypography.font(.callout, emphasized: false),
            color: theme.text,
            alignment: .left
        )
    }
}
