import AppKit
import KeelCore
import KeelDomain

// MARK: - Native NSMenu Builder (`MenuSection`, `MenuEntry`, `ContextMenuItemSpec`)

@MainActor
private final class MenuActionTrampoline: NSObject, NSMenuItemValidation {
    static let shared = MenuActionTrampoline()

    final class CommandPayload: NSObject {
        let commandId: CommandId
        let isEnabled: Bool
        let handler: @MainActor (CommandId) -> Void

        init(commandId: CommandId, isEnabled: Bool, handler: @escaping @MainActor (CommandId) -> Void) {
            self.commandId = commandId
            self.isEnabled = isEnabled
            self.handler = handler
        }
    }

    final class ContextPayload: NSObject {
        let spec: ContextMenuItemSpec
        let handler: @MainActor (ContextMenuItemSpec) -> Void

        init(spec: ContextMenuItemSpec, handler: @escaping @MainActor (ContextMenuItemSpec) -> Void) {
            self.spec = spec
            self.handler = handler
        }
    }

    /// In the menu bar macOS asks before a menu opens and before a key is taken: the answer is the menu model's.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        (menuItem.representedObject as? CommandPayload)?.isEnabled ?? menuItem.isEnabled
    }

    @objc func invokeCommand(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? CommandPayload else { return }
        payload.handler(payload.commandId)
    }

    @objc func invokeContextItem(_ sender: NSMenuItem) {
        guard let payload = sender.representedObject as? ContextPayload else { return }
        payload.handler(payload.spec)
    }
}

/// What macOS itself does for a command, as the selector of its menu item (`A21`). An item with one of these has no target:
/// AppKit finds who answers, from the text field being edited over the window to the application, and dims the item when
/// nobody does.
extension CommandId {
    @MainActor
    public var standardAction: Selector? {
        switch self {
        case .hide: return #selector(NSApplication.hide(_:))
        case .hideOthers: return #selector(NSApplication.hideOtherApplications(_:))
        case .showAll: return #selector(NSApplication.unhideAllApplications(_:))
        case .quit: return #selector(NSApplication.terminate(_:))
        case .closeWindow: return #selector(NSWindow.performClose(_:))
        case .minimize: return #selector(NSWindow.performMiniaturize(_:))
        case .zoom: return #selector(NSWindow.performZoom(_:))
        case .fullScreen: return #selector(NSWindow.toggleFullScreen(_:))
        case .cut: return #selector(NSText.cut(_:))
        case .copy: return #selector(NSText.copy(_:))
        case .paste: return #selector(NSText.paste(_:))
        case .selectAll: return #selector(NSResponder.selectAll(_:))
        case .undo: return Selector(("undo:"))
        case .redo: return Selector(("redo:"))
        default: return nil
        }
    }
}

/// Builds native AppKit `NSMenu` hierarchies from `KeelCore`'s `MenuSection`, `MenuEntry`, and `ContextMenuItemSpec` (`A13` item 5, `LIQUID-GLASS-RULES.md` §8).
@MainActor
public enum KeelMenuBuilder {
    /// Builds the full macOS main menu bar (`Keel`, `File`, `Edit`, `View`, `Trade`, `Window`, `Help`, `Simulate`).
    ///
    /// `undoTarget` answers `undo:` and `redo:`: the window would take them for itself, and it knows nothing of Keel's own undo.
    public static func buildMainMenu(
        sections: [MenuSection],
        undoTarget: AnyObject? = nil,
        onCommand: @escaping @MainActor (CommandId) -> Void
    ) -> NSMenu {
        let mainMenu = NSMenu()
        mainMenu.autoenablesItems = false
        for section in sections {
            let topItem = NSMenuItem(title: section.title, action: nil, keyEquivalent: "")
            topItem.isEnabled = section.isEnabled
            let submenu = buildMenu(
                title: section.title,
                entries: section.entries,
                includeShortcuts: true,
                isInMenuBar: true,
                undoTarget: undoTarget,
                onCommand: onCommand
            )
            mainMenu.addItem(topItem)
            mainMenu.setSubmenu(submenu, for: topItem)
        }
        return mainMenu
    }

    /// Builds an `NSMenu` from `[MenuEntry]`. Context menus pass `includeShortcuts: false`.
    public static func buildMenu(
        title: String = "",
        entries: [MenuEntry],
        includeShortcuts: Bool = true,
        isInMenuBar: Bool = false,
        undoTarget: AnyObject? = nil,
        onCommand: @escaping @MainActor (CommandId) -> Void
    ) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.autoenablesItems = isInMenuBar

        for entry in entries {
            switch entry {
            case .separator:
                menu.addItem(.separator())
            case .header(let heading):
                menu.addItem(.sectionHeader(title: heading))
            case .item(let cmd):
                let (keyEq, modMask) = includeShortcuts ? appKitKeyEquivalent(for: cmd.shortcut) : ("", NSEvent.ModifierFlags())
                let item = NSMenuItem(title: cmd.title, action: nil, keyEquivalent: keyEq)
                item.keyEquivalentModifierMask = modMask
                if let checked = cmd.isChecked {
                    item.state = checked ? .on : .off
                } else {
                    item.state = .off
                }
                // System commands (`Hide`, `Quit`, `Minimize`, `Zoom`, `Full Screen`, `Help`) render enabled (`GLASS-KIT.md` §6 `sys`).
                let effectiveEnabled = cmd.isSystemCommand ? true : cmd.isEnabled
                item.isEnabled = effectiveEnabled
                item.toolTip = effectiveEnabled ? nil : cmd.disabledReason

                if let subEntries = cmd.submenu {
                    let sub = buildMenu(
                        title: cmd.title,
                        entries: subEntries,
                        includeShortcuts: includeShortcuts,
                        isInMenuBar: isInMenuBar,
                        undoTarget: undoTarget,
                        onCommand: onCommand
                    )
                    menu.addItem(item)
                    menu.setSubmenu(sub, for: item)
                } else {
                    if isInMenuBar, let action = cmd.id.standardAction, !isUndoOrRedo(cmd.id) || undoTarget != nil {
                        item.action = action
                        item.target = isUndoOrRedo(cmd.id) ? undoTarget : nil
                    } else if !cmd.isSystemCommand {
                        item.target = MenuActionTrampoline.shared
                        item.action = #selector(MenuActionTrampoline.invokeCommand(_:))
                        item.representedObject = MenuActionTrampoline.CommandPayload(
                            commandId: cmd.id,
                            isEnabled: cmd.isEnabled,
                            handler: onCommand
                        )
                    }
                    // macOS 27 hides menu item icons (`LIQUID-GLASS-RULES.md` §8); AppKit gives items with its own selectors one
                    // unless both say no.
                    item.preferredImageVisibility = .hidden
                    item.image = nil
                    menu.addItem(item)
                }
            }
        }
        return menu
    }

    private static func isUndoOrRedo(_ id: CommandId) -> Bool { id == .undo || id == .redo }

    /// Builds a context `NSMenu` from `[ContextMenuItemSpec]` (never includes shortcuts or icons per `LIQUID-GLASS-RULES.md` §8).
    public static func buildContextMenu(
        items: [ContextMenuItemSpec],
        onSelect: @escaping @MainActor (ContextMenuItemSpec) -> Void
    ) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        for spec in items {
            if spec.title == "-" || spec.id == "sep" || spec.id.hasPrefix("sep-") {
                menu.addItem(.separator())
                continue
            }
            let item = NSMenuItem(title: spec.title, action: nil, keyEquivalent: "")
            item.keyEquivalentModifierMask = []
            item.image = nil
            item.isEnabled = spec.isEnabled
            item.toolTip = spec.isEnabled ? nil : spec.disabledReason
            if spec.isEnabled {
                item.target = MenuActionTrampoline.shared
                item.action = #selector(MenuActionTrampoline.invokeContextItem(_:))
                item.representedObject = MenuActionTrampoline.ContextPayload(spec: spec, handler: onSelect)
            }
            menu.addItem(item)
        }
        return menu
    }

    /// Maps `KeyShortcut` to AppKit's `(keyEquivalent, keyEquivalentModifierMask)` without injecting spurious `.shift` on lowercase equivalents.
    public static func appKitKeyEquivalent(for shortcut: KeyShortcut?) -> (String, NSEvent.ModifierFlags) {
        guard let shortcut else { return ("", []) }
        var mask: NSEvent.ModifierFlags = []
        if shortcut.modifiers.contains(.control) { mask.insert(.control) }
        if shortcut.modifiers.contains(.option) { mask.insert(.option) }
        if shortcut.modifiers.contains(.shift) { mask.insert(.shift) }
        if shortcut.modifiers.contains(.command) { mask.insert(.command) }

        let keyEq: String
        switch shortcut.key {
        case .character(let text):
            // AppKit treats an uppercase letter in `keyEquivalent` as implicitly requiring Shift!
            // Always use lowercase letters and drive Shift strictly via `keyEquivalentModifierMask`.
            keyEq = text.lowercased()
        case .escape:
            keyEq = "\u{001B}"
        case .return:
            keyEq = "\r"
        case .space:
            keyEq = " "
        case .tab:
            keyEq = "\t"
        case .delete:
            keyEq = "\u{0008}"
        case .forwardDelete:
            keyEq = "\u{007F}"
        case .arrowUp:
            keyEq = scalarString(NSUpArrowFunctionKey)
        case .arrowDown:
            keyEq = scalarString(NSDownArrowFunctionKey)
        case .arrowLeft:
            keyEq = scalarString(NSLeftArrowFunctionKey)
        case .arrowRight:
            keyEq = scalarString(NSRightArrowFunctionKey)
        }
        return (keyEq, mask)
    }

    private static func scalarString(_ code: Int) -> String {
        guard let scalar = UnicodeScalar(code) else { return "" }
        return String(scalar)
    }
}

// MARK: - Drawable Liquid Glass Menu View (`KeelMenuView`)

/// Drawable Liquid Glass menu surface used for custom pop-ups, offscreen snapshot rendering, and keyboard-navigable menus (`MACOS27-MEASURED.md` §6, `menu-view-dark.png`).
public final class KeelMenuView: NSView, KeelThemeable {
    public enum Row: Sendable, Hashable {
        case separator
        case header(String)
        case item(Item)
    }

    public struct Item: Sendable, Hashable, Identifiable {
        public let id: String
        public let title: String
        public let shortcutText: String?
        public let isChecked: Bool?
        public let isEnabled: Bool
        public let isDestructive: Bool
        public let hasSubmenu: Bool
        public let disabledReason: String?
        public let submenuRows: [Row]?

        public init(
            id: String,
            title: String,
            shortcutText: String? = nil,
            isChecked: Bool? = nil,
            isEnabled: Bool = true,
            isDestructive: Bool = false,
            hasSubmenu: Bool = false,
            disabledReason: String? = nil,
            submenuRows: [Row]? = nil
        ) {
            self.id = id
            self.title = title
            self.shortcutText = shortcutText
            self.isChecked = isChecked
            self.isEnabled = isEnabled
            self.isDestructive = isDestructive
            self.hasSubmenu = hasSubmenu || !(submenuRows?.isEmpty ?? true)
            self.disabledReason = disabledReason
            self.submenuRows = submenuRows
        }
    }

    public var rows: [Row] {
        didSet {
            spokenRows = nil
            scrollOffset = 0
            closeSubmenu()
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var highlightedRowIndex: Int? {
        didSet {
            ensureHighlightedRowVisible()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            needsLayout = true
            openSubmenuView?.theme = theme
            needsDisplay = true
        }
    }

    public var onSelectItem: ((String) -> Void)?
    public var onDismiss: (() -> Void)?

    public private(set) var openSubmenuView: KeelMenuView?
    public private(set) var openSubmenuRowIndex: Int?

    private let surface: KeelLayerSurfaceView
    /// The entries, above the glass: a view cannot draw over its own subviews.
    private let entries = KeelPaintView()
    private var trackingAreaRef: NSTrackingArea?
    private var typeSelectBuffer = ""
    private var lastTypeSelectTimestamp: TimeInterval = 0
    private var isSubmenuChild = false
    private var isSubmenuKeyboardActive = false
    private var scrollOffset: CGFloat = 0
    /// The rows as VoiceOver reads them. They stay the same elements while the rows do, or it would lose its place.
    private var spokenRows: [(row: Int, element: KeelChoiceElement)]?

    public init(
        rows: [Row],
        highlightedRowIndex: Int? = nil,
        theme: KeelTheme = .default,
        onSelectItem: ((String) -> Void)? = nil
    ) {
        self.rows = rows
        self.highlightedRowIndex = highlightedRowIndex
        self.theme = theme
        self.onSelectItem = onSelectItem
        self.surface = KeelLayerSurfaceView(kind: .menu, theme: theme)
        super.init(frame: .zero)
        entries.wantsLayer = true
        entries.onDraw = { [weak self] _ in self?.drawEntries() }
        addSubview(surface)
        addSubview(entries)
        setAccessibilityElement(true)
        setAccessibilityRole(.menu)
    }

    /// Convenience initializer building directly from `KeelCore`'s `[MenuEntry]`.
    public convenience init(
        entries: [MenuEntry],
        includeShortcuts: Bool = true,
        highlightedRowIndex: Int? = nil,
        theme: KeelTheme = .default,
        localizer: Localizer = .english,
        onSelectCommand: ((CommandId) -> Void)? = nil
    ) {
        let mapped = Self.mapMenuEntries(entries, includeShortcuts: includeShortcuts, localizer: localizer)
        self.init(rows: mapped, highlightedRowIndex: highlightedRowIndex, theme: theme) { rawId in
            if let cmdId = CommandId(rawValue: rawId) {
                onSelectCommand?(cmdId)
            }
        }
    }

    private static func mapMenuEntries(_ entries: [MenuEntry], includeShortcuts: Bool, localizer: Localizer) -> [Row] {
        entries.map { entry in
            switch entry {
            case .separator:
                return .separator
            case .header(let text):
                return .header(text)
            case .item(let cmd):
                let childRows = cmd.submenu.map { mapMenuEntries($0, includeShortcuts: includeShortcuts, localizer: localizer) }
                return .item(Item(
                    id: cmd.id.rawValue,
                    title: cmd.title,
                    shortcutText: includeShortcuts ? cmd.shortcut?.displayString(in: localizer) : nil,
                    isChecked: cmd.isChecked,
                    isEnabled: cmd.isSystemCommand ? true : cmd.isEnabled,
                    isDestructive: cmd.isDestructive,
                    hasSubmenu: cmd.submenu != nil,
                    disabledReason: cmd.disabledReason,
                    submenuRows: childRows
                ))
            }
        }
    }

    /// Convenience initializer building directly from `KeelCore`'s `[ContextMenuItemSpec]` (no shortcuts, no icons).
    public convenience init(
        contextItems: [ContextMenuItemSpec],
        highlightedRowIndex: Int? = nil,
        theme: KeelTheme = .default,
        onSelectSpec: ((ContextMenuItemSpec) -> Void)? = nil
    ) {
        let byId = Dictionary(uniqueKeysWithValues: contextItems.map { ($0.id, $0) })
        let mapped: [Row] = contextItems.map { spec in
            if spec.title == "-" || spec.id == "sep" || spec.id.hasPrefix("sep-") {
                return .separator
            }
            return .item(Item(
                id: spec.id,
                title: spec.title,
                shortcutText: nil,
                isChecked: nil,
                isEnabled: spec.isEnabled,
                isDestructive: spec.isDestructive,
                hasSubmenu: false,
                disabledReason: spec.disabledReason
            ))
        }
        self.init(rows: mapped, highlightedRowIndex: highlightedRowIndex, theme: theme) { rawId in
            if let spec = byId[rawId] {
                onSelectSpec?(spec)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var isFlipped: Bool { true }
    override public var acceptsFirstResponder: Bool { true }

    private var reservesCheckColumn: Bool {
        rows.contains { row in
            if case .item(let it) = row { return it.isChecked != nil }
            return false
        }
    }

    private var maxScrollOffset: CGFloat {
        max(0, intrinsicContentSize.height - bounds.height)
    }

    private func ensureHighlightedRowVisible() {
        guard let idx = highlightedRowIndex, maxScrollOffset > 0 else { return }
        let rects = rowRects()
        guard rects.indices.contains(idx) else { return }
        let r = rects[idx]
        let pad = KeelMetrics.menuPadding
        if r.minY < pad {
            scrollOffset = max(0, scrollOffset - (pad - r.minY))
        } else if r.maxY > bounds.height - pad {
            scrollOffset = min(maxScrollOffset, scrollOffset + (r.maxY - (bounds.height - pad)))
        }
    }

    private func rowRects() -> [CGRect] {
        var y = KeelMetrics.menuPadding - scrollOffset
        var rects: [CGRect] = []
        for row in rows {
            let h: CGFloat
            switch row {
            case .separator: h = KeelMetrics.menuSeparatorHeight
            case .header: h = KeelMetrics.menuHeaderHeight
            case .item: h = KeelMetrics.menuItemHeight
            }
            rects.append(CGRect(x: 0, y: y, width: bounds.width, height: h))
            y += h
        }
        return rects
    }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.font(.body)
        let headFont = KeelTypography.font(.subheadline, emphasized: true)
        let leadPad: CGFloat = reservesCheckColumn ? 31 : 17
        var maxW: CGFloat = 96

        var totalH = KeelMetrics.menuPadding * 2
        for row in rows {
            switch row {
            case .separator:
                totalH += KeelMetrics.menuSeparatorHeight
            case .header(let text):
                totalH += KeelMetrics.menuHeaderHeight
                let w = 17 + KeelTypography.measureSingleLine(text, font: headFont).width + 17
                maxW = max(maxW, w)
            case .item(let item):
                totalH += KeelMetrics.menuItemHeight
                var w = leadPad + KeelTypography.measureSingleLine(item.title, font: font).width + 16
                if let key = item.shortcutText, !key.isEmpty {
                    w += 28 + KeelTypography.measureSingleLine(key, font: font).width
                } else if item.hasSubmenu {
                    w += 11.5
                }
                maxW = max(maxW, w)
            }
        }
        return NSSize(width: ceil(maxW), height: ceil(totalH))
    }

    override public func layout() {
        super.layout()
        scrollOffset = min(scrollOffset, maxScrollOffset)
        surface.place(in: bounds, card: bounds, radius: KeelMetrics.menuCornerRadius, theme: theme)
        entries.frame = bounds
        positionSubmenuView()
    }

    override public func scrollWheel(with event: NSEvent) {
        let maxOff = maxScrollOffset
        guard maxOff > 0 else {
            super.scrollWheel(with: event)
            return
        }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 14
        let next = min(max(0, scrollOffset - delta), maxOff)
        if abs(next - scrollOffset) > 0.25 {
            scrollOffset = next
            entries.needsDisplay = true
        }
    }

    override public var needsDisplay: Bool {
        willSet { if newValue { entries.needsDisplay = true } }
    }

    override public func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil {
            openSubmenuView?.removeFromSuperview()
        }
        super.viewWillMove(toSuperview: newSuperview)
    }

    override public func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let host = superview, let child = openSubmenuView, child.superview !== host {
            host.addSubview(child)
            positionSubmenuView()
        }
    }

    private var firstEnabledRowIndex: Int? {
        rows.firstIndex {
            if case .item(let it) = $0 { return it.isEnabled }
            return false
        }
    }

    public func containsPointInHierarchy(_ pointInSuperview: CGPoint) -> Bool {
        if frame.contains(pointInSuperview) {
            return true
        }
        return openSubmenuView?.containsPointInHierarchy(pointInSuperview) == true
    }

    @discardableResult
    public func openSubmenu(atRow rowIndex: Int, focusFirstItem: Bool = false) -> Bool {
        guard rows.indices.contains(rowIndex),
              case .item(let item) = rows[rowIndex],
              item.isEnabled,
              let subRows = item.submenuRows,
              !subRows.isEmpty else {
            return false
        }
        highlightedRowIndex = rowIndex
        if openSubmenuRowIndex == rowIndex, let existing = openSubmenuView {
            if focusFirstItem {
                existing.highlightedRowIndex = existing.firstEnabledRowIndex
                isSubmenuKeyboardActive = true
                window?.makeFirstResponder(existing)
            }
            positionSubmenuView()
            return true
        }
        closeSubmenu()
        highlightedRowIndex = rowIndex
        let child = KeelMenuView(
            rows: subRows,
            theme: theme
        )
        child.isSubmenuChild = true
        child.setAccessibilityLabel(item.title)
        if focusFirstItem {
            child.highlightedRowIndex = child.firstEnabledRowIndex
        }
        child.onSelectItem = { [weak self] id in
            self?.onSelectItem?(id)
        }
        child.onDismiss = { [weak self] in
            self?.closeSubmenu(restoreFocus: true)
        }
        openSubmenuView = child
        openSubmenuRowIndex = rowIndex
        isSubmenuKeyboardActive = focusFirstItem
        if let host = superview {
            host.addSubview(child)
            positionSubmenuView()
        } else {
            let childSize = child.intrinsicContentSize
            child.frame = CGRect(
                x: max(120, intrinsicContentSize.width) - 3,
                y: 0,
                width: childSize.width,
                height: childSize.height
            )
        }
        if focusFirstItem {
            window?.makeFirstResponder(child)
        }
        needsDisplay = true
        return true
    }

    public func closeSubmenu(restoreFocus: Bool = false) {
        openSubmenuView?.closeSubmenu(restoreFocus: false)
        openSubmenuView?.removeFromSuperview()
        openSubmenuView = nil
        openSubmenuRowIndex = nil
        isSubmenuKeyboardActive = false
        if restoreFocus {
            window?.makeFirstResponder(self)
        }
        needsDisplay = true
    }

    /// The menu that the keys go to: this one, or the submenu that a key opened.
    public var keyboardView: KeelMenuView {
        isSubmenuKeyboardActive ? (openSubmenuView?.keyboardView ?? self) : self
    }

    private func positionSubmenuView() {
        guard let child = openSubmenuView,
              let idx = openSubmenuRowIndex,
              let host = superview else {
            return
        }
        let rects = rowRects()
        guard idx < rects.count else { return }
        let rowInHost = host.convert(rects[idx], from: self)
        let childSize = child.intrinsicContentSize
        let hostBounds = host.bounds.width > 0 && host.bounds.height > 0
            ? host.bounds.insetBy(dx: 8, dy: 6)
            : CGRect(x: 0, y: 0, width: 1440, height: 900)
        var x = frame.maxX - 3
        if x + childSize.width > hostBounds.maxX {
            x = frame.minX - childSize.width + 3
        }
        x = min(max(hostBounds.minX, x), max(hostBounds.minX, hostBounds.maxX - childSize.width))
        var y = rowInHost.minY - KeelMetrics.menuPadding
        y = min(max(hostBounds.minY, y), max(hostBounds.minY, hostBounds.maxY - childSize.height))
        child.frame = CGRect(x: x.rounded(), y: y.rounded(), width: childSize.width, height: childSize.height)
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingAreaRef { removeTrackingArea(trackingAreaRef) }
        let area = KeelTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override public func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let rects = rowRects()
        if let idx = rects.firstIndex(where: { $0.contains(pt) }),
           case .item(let item) = rows[idx] {
            highlightedRowIndex = item.isEnabled ? idx : nil
            toolTip = item.isEnabled ? nil : item.disabledReason
            if item.isEnabled, let sub = item.submenuRows, !sub.isEmpty {
                _ = openSubmenu(atRow: idx, focusFirstItem: false)
            } else if openSubmenuRowIndex != nil {
                closeSubmenu()
            }
        } else {
            if openSubmenuRowIndex == nil {
                highlightedRowIndex = nil
            }
            toolTip = nil
        }
    }

    override public func mouseExited(with event: NSEvent) {
        if openSubmenuRowIndex == nil {
            highlightedRowIndex = nil
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard let idx = rowRects().firstIndex(where: { $0.contains(pt) }) else { return }
        choose(row: idx, focusesSubmenu: false)
    }

    private func choose(row idx: Int, focusesSubmenu: Bool) {
        guard rows.indices.contains(idx), case .item(let item) = rows[idx], item.isEnabled else { return }
        if let sub = item.submenuRows, !sub.isEmpty {
            _ = openSubmenu(atRow: idx, focusFirstItem: focusesSubmenu)
            return
        }
        guard !item.hasSubmenu else { return }
        onSelectItem?(item.id)
    }

    // MARK: VoiceOver

    /// The rows are drawn; VoiceOver gets one element for each: its title, its tick, why it is dimmed, its shortcut.
    override public func accessibilityChildren() -> [Any]? {
        speakableRows().map(\.element)
    }

    override public func accessibilitySelectedChildren() -> [Any]? {
        speakableRows().filter { $0.row == highlightedRowIndex }.map(\.element)
    }

    private func speakableRows() -> [(row: Int, element: KeelChoiceElement)] {
        let rects = rowRects()
        if let spokenRows {
            for (row, element) in spokenRows { element.place(at: rects[row], in: self) }
            return spokenRows
        }
        let made = rows.indices.compactMap { idx -> (row: Int, element: KeelChoiceElement)? in
            switch rows[idx] {
            case .separator:
                return nil
            case .header(let title):
                return (idx, KeelChoiceElement.text(title, rect: rects[idx], in: self))
            case .item(let item):
                return (idx, KeelChoiceElement.make(
                    label: item.title,
                    help: item.isEnabled ? item.shortcutText : item.disabledReason,
                    role: .menuItem,
                    rect: rects[idx],
                    in: self,
                    isSelected: item.isChecked,
                    isEnabled: item.isEnabled,
                    onPress: { [weak self] in self?.choose(row: idx, focusesSubmenu: true) }
                ))
            }
        }
        spokenRows = made
        return made
    }

    /// Tells VoiceOver where the arrow keys have gone.
    private func speakHighlight() {
        guard NSWorkspace.shared.isVoiceOverEnabled,
              let element = speakableRows().first(where: { $0.row == highlightedRowIndex })?.element else { return }
        NSAccessibility.post(element: element, notification: .focusedUIElementChanged)
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
    }

    override public func keyDown(with event: NSEvent) {
        if isSubmenuKeyboardActive,
           let child = openSubmenuView,
           window?.firstResponder !== child {
            child.keyDown(with: event)
            return
        }
        if event.keyCode == 49, isTypingName(at: event.timestamp) {
            selectByTyping(event)
            return
        }
        switch event.keyCode {
        case 53: // Escape
            if openSubmenuView != nil {
                closeSubmenu(restoreFocus: true)
            } else {
                onDismiss?()
            }
        case 124: // Right
            if let idx = highlightedRowIndex {
                _ = openSubmenu(atRow: idx, focusFirstItem: true)
            }
        case 123: // Left
            if openSubmenuView != nil {
                closeSubmenu(restoreFocus: true)
            } else if isSubmenuChild {
                onDismiss?()
            }
        case 125: // Down
            if openSubmenuView != nil { closeSubmenu() }
            moveHighlight(delta: 1)
        case 126: // Up
            if openSubmenuView != nil { closeSubmenu() }
            moveHighlight(delta: -1)
        case 36, 76, 49: // Return, Enter or Space
            if let idx = highlightedRowIndex,
               rows.indices.contains(idx),
               case .item(let item) = rows[idx],
               item.isEnabled {
                if let sub = item.submenuRows, !sub.isEmpty {
                    _ = openSubmenu(atRow: idx, focusFirstItem: true)
                } else if !item.hasSubmenu {
                    onSelectItem?(item.id)
                }
            }
        default:
            // An open menu keeps every key: what lies behind it hears nothing.
            selectByTyping(event)
        }
    }

    private func selectByTyping(_ event: NSEvent) {
        guard let chars = event.charactersIgnoringModifiers,
              !chars.isEmpty,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return }
        if event.timestamp - lastTypeSelectTimestamp > 1.0 {
            typeSelectBuffer = ""
        }
        lastTypeSelectTimestamp = event.timestamp
        typeSelectBuffer += chars.lowercased()
        if let hit = rows.firstIndex(where: {
            if case .item(let it) = $0 {
                return it.isEnabled && it.title.lowercased().hasPrefix(typeSelectBuffer)
            }
            return false
        }) {
            highlightedRowIndex = hit
            speakHighlight()
        }
    }

    /// Whether a space goes on with the name that is being typed instead of choosing the highlighted entry.
    private func isTypingName(at timestamp: TimeInterval) -> Bool {
        guard !typeSelectBuffer.isEmpty, timestamp - lastTypeSelectTimestamp <= 1.0 else { return false }
        return rows.contains { row in
            guard case .item(let item) = row, item.isEnabled else { return false }
            return item.title.lowercased().hasPrefix(typeSelectBuffer + " ")
        }
    }

    private func moveHighlight(delta: Int) {
        guard !rows.isEmpty else { return }
        let start = highlightedRowIndex ?? (delta > 0 ? -1 : 0)
        for step in 1...rows.count {
            let idx = (start + delta * step + rows.count * 2) % rows.count
            if case .item(let it) = rows[idx], it.isEnabled {
                highlightedRowIndex = idx
                speakHighlight()
                return
            }
        }
    }

    private func drawEntries() {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }

        let clipScroll = maxScrollOffset > 0
        if clipScroll {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rect.insetBy(dx: 0, dy: KeelMetrics.menuPadding)).addClip()
        }
        defer {
            if clipScroll { NSGraphicsContext.restoreGraphicsState() }
        }

        let hasCheck = reservesCheckColumn
        let leadX: CGFloat = hasCheck ? 31 : 17
        let rects = rowRects()
        let font = KeelTypography.font(.body)
        let headFont = KeelTypography.font(.subheadline, emphasized: true)

        for (idx, row) in rows.enumerated() where idx < rects.count {
            let r = rects[idx]
            if clipScroll, r.maxY < 0 || r.minY > rect.height { continue }
            switch row {
            case .separator:
                let sep = NSBezierPath()
                sep.lineWidth = 1.0
                let y = r.midY
                sep.move(to: CGPoint(x: hasCheck ? 30 : 16, y: y))
                sep.line(to: CGPoint(x: rect.width - 16, y: y))
                theme.menuSeparator.setStroke()
                sep.stroke()

            case .header(let heading):
                let hRect = CGRect(x: 17, y: r.minY + 5, width: max(0, rect.width - 34), height: 14)
                KeelTypography.drawSingleLine(heading, in: hRect, font: headFont, color: theme.glassSecondaryInk, alignment: .left)

            case .item(let item):
                let isHi = (highlightedRowIndex == idx && item.isEnabled)
                if isHi {
                    let hiRect = r.insetBy(dx: 5, dy: 0)
                    KeelDrawing.fillRoundedRect(hiRect, radius: KeelMetrics.menuHighlightRadius, color: theme.tint)
                }

                let fg: NSColor
                if !item.isEnabled {
                    fg = theme.menuDisabled
                } else if isHi {
                    fg = theme.onTint
                } else if item.isDestructive {
                    fg = theme.destructiveInk
                } else {
                    fg = theme.menuText
                }

                if item.isChecked == true {
                    let ckRect = CGRect(x: 10.5, y: r.midY - 7, width: 14, height: 14)
                    KeelDrawing.drawIcon(.tick, box: 14, in: ckRect, color: fg)
                }

                var trailReserved: CGFloat = 16
                if let key = item.shortcutText, !key.isEmpty {
                    let keyW = KeelTypography.measureSingleLine(key, font: font).width
                    let keyRect = CGRect(x: rect.width - 16 - keyW, y: r.minY, width: keyW + 2, height: r.height)
                    let keyColor = isHi ? theme.onTint : item.isEnabled ? theme.menuShortcut : theme.menuDisabled
                    KeelTypography.drawSingleLine(key, in: keyRect, font: font, color: keyColor, alignment: .right)
                    trailReserved = 16 + keyW + 8
                } else if item.hasSubmenu {
                    let chevRect = CGRect(x: rect.width - 27.5, y: r.midY - 6.5, width: 13, height: 13)
                    KeelDrawing.drawIcon(.disclosure, box: 13, in: chevRect, color: isHi ? theme.onTint : item.isEnabled ? theme.menuShortcut : theme.menuDisabled)
                    trailReserved = 28
                }

                let titleRect = CGRect(
                    x: leadX,
                    y: r.minY,
                    width: max(0, rect.width - leadX - trailReserved),
                    height: r.height
                )
                KeelTypography.drawSingleLine(item.title, in: titleRect, font: font, color: fg, alignment: .left)
            }
        }
    }
}
