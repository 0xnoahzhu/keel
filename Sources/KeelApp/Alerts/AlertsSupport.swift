import AppKit
import KeelCore
import KeelUI

// MARK: - Surfaces Laid Out from the Leading Edge

/// Base of the alert surfaces. Frames are given from the leading edge and mirrored where the language runs from the right.
@MainActor
class AlertsSurfaceView: KeelFlippedView, KeelThemeable {
    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            if theme.layoutDirection != oldValue.layoutDirection {
                needsLayout = true
            }
            needsDisplay = true
        }
    }

    init(theme: KeelTheme) {
        self.theme = theme
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    var isRightToLeft: Bool { theme.layoutDirection == .rightToLeft }

    /// What the last layout was made for.
    private var laidOutContents: [AnyHashable?] = []

    /// Asks for a new layout when something that is shown has changed. The store reports every price of the market, and most
    /// of them change nothing here.
    @discardableResult
    func layoutIfChanged(_ contents: [AnyHashable?]) -> Bool {
        guard contents != laidOutContents else { return false }
        laidOutContents = contents
        needsLayout = true
        needsDisplay = true
        return true
    }

    /// `rect` counted from the leading edge, in the view's own coordinates.
    func leading(_ rect: CGRect) -> CGRect {
        guard isRightToLeft else { return rect }
        return CGRect(x: bounds.width - rect.maxX, y: rect.minY, width: rect.width, height: rect.height)
    }

    func place(_ view: NSView, x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        view.frame = leading(CGRect(x: x, y: y, width: max(0, width), height: max(0, height)))
    }

    /// Places a control in its own size, centered on `midY`, and returns the edge after it.
    @discardableResult
    func place(_ view: NSView, x: CGFloat, midY: CGFloat, width: CGFloat? = nil) -> CGFloat {
        let size = view.intrinsicContentSize
        let shownWidth = width ?? size.width
        place(view, x: x, y: (midY - size.height * 0.5).rounded(), width: shownWidth, height: size.height)
        return x + shownWidth
    }

    func hairline(from start: CGPoint, to end: CGPoint, color: NSColor, width: CGFloat = 1) {
        let path = NSBezierPath()
        path.lineWidth = width
        path.move(to: start)
        path.line(to: end)
        color.setStroke()
        path.stroke()
    }

    // MARK: The Keyboard

    /// Set on the surfaces that hear keys: the New Alert window, the popover and the page.
    var keyboard: AlertsKeyboard?

    /// The surface around `view` that hears the keys.
    static func keySurface(around view: NSView) -> AlertsSurfaceView? {
        sequence(first: view, next: \.superview).lazy.compactMap { $0 as? AlertsSurfaceView }.first { $0.keyboard != nil }
    }

    /// Whether a field or a button of this view has the keyboard.
    var hasKeys: Bool {
        Self.keySurface(around: self)?.keyboard?.owner?.isDescendant(of: self) ?? false
    }

    @discardableResult
    func giveKeys(to field: NSView) -> Bool {
        Self.keySurface(around: self)?.keyboard?.give(to: field) ?? false
    }

    /// Clicking a control takes the keyboard to it. The surface around it takes it back: its keys go on working, and Space
    /// does not press a button once more that stands for another row by then.
    func reclaimKeys() {
        guard let surface = Self.keySurface(around: self) else { return }
        surface.keyboard?.give(to: surface)
    }
}

// MARK: - The Keyboard

/// Who has the keyboard. In the app the window knows; where there is none, in tests and pictures, this remembers who would
/// have it.
@MainActor
final class AlertsKeyboard {
    /// The root of the window, which hears the keys when nobody else does.
    weak var root: NSView?
    private weak var ownerWithoutWindow: NSView?

    /// `nil` while nobody has it: the window beeps at every key then.
    var owner: NSView? {
        guard let window = root?.window else { return ownerWithoutWindow }
        return window.firstResponder as? NSView
    }

    @discardableResult
    func give(to view: NSView) -> Bool {
        if let window = view.window { return KeelKeyboard.of(window).give(to: view) }
        guard root?.window == nil else { return false }
        ownerWithoutWindow = view
        return true
    }

    /// A control that Return and Space press while it has the keyboard.
    static func isPressedByKeys(_ view: NSView) -> Bool {
        view is KeelButton || view is KeelIconButton || view is KeelSwitch || view is KeelPullDownButton || view is KeelChip
            || view is KeelTabBar
    }
}

/// Who had the keyboard before a surface took it, and gets it back when the surface goes away. Only where there is no window, in
/// tests and pictures: in the app `KeelKeyboard` sees surfaces come and go.
@MainActor
struct AlertsKeyboardLoan {
    private weak var lender: NSView?

    /// A button only got the keyboard from the click that opened `surface`, and a text field is left: neither gets it back.
    mutating func begin(for surface: NSView, keyboard: AlertsKeyboard) {
        guard keyboard.root?.window == nil, let owner = keyboard.owner, !owner.isDescendant(of: surface) else { return }
        lender = owner is NSText || AlertsKeyboard.isPressedByKeys(owner) ? nil : owner
    }

    /// Gives the keyboard back, or to the root of the window, unless something else has taken it already.
    mutating func end(for surface: NSView, keyboard: AlertsKeyboard) {
        defer { lender = nil }
        guard let root = keyboard.root, root.window == nil, keyboard.owner?.isDescendant(of: surface) ?? true else { return }
        keyboard.give(to: lender.flatMap { $0.isDescendant(of: root) ? $0 : nil } ?? root)
    }
}

// MARK: - Text

/// Ink of a text, resolved against the theme when it is drawn.
enum AlertsInk: Sendable {
    case text
    case muted
    case warning
    case danger
    case rise
    case fall
    case onGlass
    case mutedOnGlass

    @MainActor
    func color(in theme: KeelTheme) -> NSColor {
        switch self {
        case .text: return theme.text
        case .muted: return theme.muted
        case .warning: return theme.warning
        case .danger: return theme.danger
        case .rise: return theme.rise
        case .fall: return theme.fall
        case .onGlass: return theme.glassInk
        case .mutedOnGlass: return theme.glassSecondaryInk
        }
    }
}

/// One line or one paragraph of text with the line height of the design.
@MainActor
final class AlertsTextView: NSView, KeelThemeable {
    enum Placement {
        case leading
        case trailing
        case center
    }

    var text: String {
        didSet {
            guard text != oldValue else { return }
            setAccessibilityElement(!text.isEmpty)
            setAccessibilityLabel(text)
            needsDisplay = true
        }
    }

    var ink: AlertsInk {
        didSet { if ink != oldValue { needsDisplay = true } }
    }

    /// Below 1 for a text that steps back, such as the sentence of a paused alert.
    var strength: CGFloat = 1 {
        didSet { if strength != oldValue { needsDisplay = true } }
    }

    var theme: KeelTheme {
        didSet { if theme != oldValue { needsDisplay = true } }
    }

    private let size: CGFloat
    private let weight: NSFont.Weight
    private let nominalLineHeight: CGFloat
    var font: NSFont { KeelTypography.systemFont(ofSize: size, weight: weight) }
    var lineHeight: CGFloat { KeelTypography.lineHeight(nominalLineHeight) }
    let wraps: Bool
    let placement: Placement

    init(
        size: CGFloat,
        lineHeight: CGFloat,
        weight: NSFont.Weight = .regular,
        ink: AlertsInk = .text,
        wraps: Bool = false,
        placement: Placement = .leading,
        theme: KeelTheme
    ) {
        self.text = ""
        self.size = size
        self.weight = weight
        self.nominalLineHeight = lineHeight
        self.ink = ink
        self.wraps = wraps
        self.placement = placement
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(false)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }

    /// Clicks belong to the row or the window around the text.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var fittingWidth: CGFloat {
        text.isEmpty ? 0 : KeelTypography.measureSingleLine(text, font: font).width + 1
    }

    override var intrinsicContentSize: NSSize { NSSize(width: fittingWidth, height: lineHeight) }

    var isTruncated: Bool { !wraps && fittingWidth > bounds.width + 1 }

    func height(forWidth width: CGFloat) -> CGFloat {
        guard !text.isEmpty, width > 0 else { return 0 }
        guard wraps else { return lineHeight }
        let box = attributedText.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        return max(1, (box.height / lineHeight).rounded()) * lineHeight
    }

    private var alignment: NSTextAlignment {
        let isRightToLeft = theme.layoutDirection == .rightToLeft
        switch placement {
        case .leading: return isRightToLeft ? .right : .left
        case .trailing: return isRightToLeft ? .left : .right
        case .center: return .center
        }
    }

    private var color: NSColor {
        let color = ink.color(in: theme)
        return strength < 1 ? color.withAlphaComponent(color.alphaComponent * strength) : color
    }

    private var attributedText: NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.minimumLineHeight = lineHeight
        paragraph.maximumLineHeight = lineHeight
        // AppKit puts the extra height of a line above the letters; the design has them in its middle.
        let naturalHeight = font.ascender - font.descender + font.leading
        return NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph,
            .baselineOffset: max(0, (lineHeight - naturalHeight) * 0.5)
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !text.isEmpty, bounds.width > 0 else { return }
        if wraps {
            attributedText.draw(with: bounds, options: [.usesLineFragmentOrigin, .usesFontLeading])
        } else {
            KeelTypography.drawSingleLine(text, in: bounds, font: font, color: color, alignment: alignment)
        }
    }
}

// MARK: - Menus

/// One line of a menu that an alert surface opens.
enum AlertsMenuLine {
    case separator
    case header(String)
    case item(
        title: String,
        isChecked: Bool? = nil,
        isDestructive: Bool = false,
        disabledReason: String? = nil,
        action: @MainActor () -> Void
    )
}

/// Shows the pull-down and context menus of the alert surfaces as the store's context menu.
///
/// The store knows that a menu is open, so Escape closes it like every other menu. The lines themselves, with their check
/// marks and what they do, stay here: `MainWindowController` hands over the menu view it made and gets it back filled in.
@MainActor
public final class AlertsMenuPresenter {
    private static let idPrefix = "alerts.menu."

    private let store: KeelStore
    let keyboard = AlertsKeyboard()

    /// The view that menus are placed in: the root of the window.
    weak var rootView: NSView? {
        didSet { keyboard.root = rootView }
    }

    private var lines: [AlertsMenuLine] = []
    /// Gets the keyboard back once the menu is closed.
    private weak var keySurface: NSView?
    private weak var shownMenu: KeelMenuView?
    private var outsideClickView: AlertsOutsideClickView?

    init(store: KeelStore) {
        self.store = store
    }

    var isOpen: Bool {
        store.overlays.contextMenu?.items.first?.id.hasPrefix(Self.idPrefix) == true
    }

    /// The lines of the open menu, for tests and accessibility.
    var openTitles: [String] {
        guard isOpen else { return [] }
        return lines.compactMap { line in
            switch line {
            case .separator: return nil
            case .header(let title): return title
            case .item(let title, _, _, _, _): return title
            }
        }
    }

    var checkedTitles: [String] {
        guard isOpen else { return [] }
        return lines.compactMap { line in
            if case .item(let title, true?, _, _, _) = line { return title }
            return nil
        }
    }

    /// Opens a menu under a button.
    func open(_ lines: [AlertsMenuLine], under button: NSView) {
        let corner = CGPoint(
            x: button.bounds.minX,
            y: button.isFlipped ? button.bounds.maxY : button.bounds.minY
        )
        open(lines, at: corner, in: button)
    }

    /// Opens a menu at a point of `view`, such as the pointer.
    func open(_ lines: [AlertsMenuLine], at point: CGPoint, in view: NSView) {
        guard !lines.isEmpty else { return }
        self.lines = lines
        keySurface = AlertsSurfaceView.keySurface(around: view)
        let origin = rootView.map { view.convert(point, to: $0) } ?? view.convert(point, to: nil)
        store.presentContextMenu(ContextMenuOverlay(x: Double(origin.x), y: Double(origin.y), items: specs))
    }

    /// Runs the line called `title`, as a click on it would.
    @discardableResult
    func choose(_ title: String) -> Bool {
        guard isOpen else { return false }
        for (index, line) in lines.enumerated() {
            if case .item(title, _, _, _, _) = line {
                return choose(id: Self.id(index))
            }
        }
        return false
    }

    /// An open menu has the keyboard. The window asks before it passes a key on: Return has closed the menu by then and must not
    /// act once more on what is behind it. Escape and the shortcuts stay the store's.
    func hasKey(_ event: NSEvent) -> Bool {
        isOpen && event.keyCode != 53 && event.modifierFlags.isDisjoint(with: [.command, .control])
    }

    /// Fills in the view of the open menu, or puts everything away once no menu of the alert surfaces is open.
    func adopt(_ menuView: KeelMenuView?) {
        if isOpen, let menuView, menuView === shownMenu { return }
        outsideClickView?.removeFromSuperview()
        guard isOpen, let menuView else {
            shownMenu = nil
            outsideClickView = nil
            if !isOpen, !lines.isEmpty {
                lines = []
                keySurface.map { _ = keyboard.give(to: $0) }
                keySurface = nil
            }
            return
        }
        menuView.rows = rows
        menuView.onSelectItem = { [weak self] id in
            _ = self?.choose(id: id)
        }
        // The store closes the menu on Escape. Closing it here as well would leave the same key for the window behind.
        menuView.onDismiss = nil
        shownMenu = menuView
        if let parent = menuView.superview {
            let catcher = AlertsOutsideClickView { [weak self] in
                self?.store.presentContextMenu(nil)
            }
            catcher.frame = parent.bounds
            catcher.autoresizingMask = [.width, .height]
            parent.addSubview(catcher, positioned: .below, relativeTo: menuView)
            outsideClickView = catcher
        }
        keyboard.give(to: menuView)
    }

    private func choose(id: String) -> Bool {
        guard let index = lines.indices.first(where: { Self.id($0) == id }),
              case .item(_, _, _, let disabledReason, let action) = lines[index],
              disabledReason == nil else {
            return false
        }
        store.presentContextMenu(nil)
        action()
        return true
    }

    private static func id(_ index: Int) -> String { "\(idPrefix)\(index)" }

    private var specs: [ContextMenuItemSpec] {
        lines.enumerated().map { index, line in
            switch line {
            case .separator:
                return ContextMenuItemSpec(id: Self.id(index), title: "-")
            case .header(let title):
                return ContextMenuItemSpec(id: Self.id(index), title: title, isEnabled: false)
            case .item(let title, _, let isDestructive, let reason, _):
                return ContextMenuItemSpec(
                    id: Self.id(index),
                    title: title,
                    isEnabled: reason == nil,
                    isDestructive: isDestructive,
                    disabledReason: reason
                )
            }
        }
    }

    private var rows: [KeelMenuView.Row] {
        lines.enumerated().map { index, line in
            switch line {
            case .separator:
                return .separator
            case .header(let title):
                return .header(title)
            case .item(let title, let isChecked, let isDestructive, let reason, _):
                return .item(KeelMenuView.Item(
                    id: Self.id(index),
                    title: title,
                    isChecked: isChecked,
                    isEnabled: reason == nil,
                    isDestructive: isDestructive,
                    disabledReason: reason
                ))
            }
        }
    }
}

/// Covers the window under an open menu: a click beside the menu closes it and does nothing else.
@MainActor
private final class AlertsOutsideClickView: KeelFlippedView {
    private let onClick: () -> Void

    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func mouseDown(with event: NSEvent) { onClick() }
    override func rightMouseDown(with event: NSEvent) { onClick() }
}
