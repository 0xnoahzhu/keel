import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Programmatic `52 pt` floating macOS 27 Liquid Glass toolbar controller (`PLAN.md` A01, `LIQUID-GLASS-RULES.md` §3,
/// `MACOS27-MEASURED.md` §2, `TOOLBAR-FIX.md`, `FEATURE-SPEC.md` §1, §8, §9.5).
///
/// Enforces all owner & Liquid Glass toolbar rules:
/// - Bare `DU0000000` + `PAPER`/`LIVE` tag + session status text with **no** green connection dot and **no** glass backing.
/// - **No** Settings gear button (`Keel › Settings…` / `⌘,` only).
/// - Conditional `List | Gallery` switcher (shown only on `Portfolio` and `Trade` chart view), Quick Look eye,
///   conditional tinted `Back to Today` capsule (while replaying), `Bell + Lock` capsule, and trailing `⌘K` search field
///   shrinking from `232 pt` to `168 pt` before the session text truncates.
@MainActor
public final class ToolbarController: NSObject, NSToolbarDelegate {
    public static let toolbarIdentifier = NSToolbar.Identifier("KeelMainWorkspaceToolbar")

    public let store: KeelStore
    public let toolbarView: ToolbarBarView

    public var sidebarWidth: CGFloat = KeelMetrics.sidebarDefaultWidth {
        didSet {
            toolbarView.sidebarWidth = sidebarWidth
        }
    }

    public var theme: KeelTheme {
        didSet {
            toolbarView.theme = theme
        }
    }

    private var observerToken: UUID?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        self.toolbarView = ToolbarBarView(store: store, theme: theme)
        super.init()

        observerToken = store.addObserver(isVisible: { [weak store] in
            guard let store else { return false }
            return !store.isLocked && store.isToolbarVisible
        }) { [weak self] in
            self?.reloadFromStore()
        }
        reloadFromStore()
    }

    public func reloadFromStore() {
        toolbarView.reloadFromStore()
    }

    /// A08: gives the bell its help tag, its slash while alerts are quiet, and the popover that opens on every alert.
    public var notifications: NotificationsViewModel? {
        get { toolbarView.notifications }
        set { toolbarView.notifications = newValue }
    }

    /// Returns the Bell button's anchor rectangle in `coordinateView` coordinates for placing `BellPopoverController`.
    public func bellButtonAnchor(in coordinateView: NSView) -> CGRect {
        toolbarView.bellButtonAnchor(in: coordinateView)
    }

    /// Returns the Search field's anchor rectangle in `coordinateView` coordinates for placing `CommandPalettePopover`.
    public func searchFieldAnchor(in coordinateView: NSView) -> CGRect {
        toolbarView.searchFieldAnchor(in: coordinateView)
    }
}

@MainActor
public final class ToolbarBarView: KeelFlippedView, KeelThemeable {
    public let store: KeelStore

    public var sidebarWidth: CGFloat = KeelMetrics.sidebarDefaultWidth {
        didSet {
            if sidebarWidth != oldValue {
                needsLayout = true
                needsDisplay = true
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            sidebarToggleGroup.theme = theme
            accountModeTagView.theme = theme
            displayModeControl.theme = theme
            quickLookGroup.theme = theme
            backToTodayGroup.theme = theme
            bellAndLockGroup.theme = theme
            searchField.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public let sidebarToggleGroup: KeelGlassCapsuleGroup
    public let accountModeTagView: KeelTagView
    public let displayModeControl: KeelSegmentedControl
    public let quickLookGroup: KeelGlassCapsuleGroup
    public let backToTodayGroup: KeelGlassCapsuleGroup
    public let bellAndLockGroup: KeelGlassCapsuleGroup
    public let searchField: KeelSearchField

    private var currentStatus: ToolbarStatusSnapshot
    private var lastRenderedToolbarKey: ToolbarRenderKey?
    private var titleTextFrame: CGRect = .zero
    private var accountIdTextFrame: CGRect = .zero
    private var subtitleTextFrame: CGRect = .zero

    private struct ToolbarRenderKey: Equatable {
        let status: ToolbarStatusSnapshot
        let showSidebar: Bool
        let language: SupportedLanguage
        let bell: NotificationBell?
        let isBellOpen: Bool
    }

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let status = store.toolbarStatus
        self.currentStatus = status
        let a11y = store.accessibilityLabels

        self.sidebarToggleGroup = KeelGlassCapsuleGroup(
            items: [
                KeelGlassCapsuleItem(
                    id: "sidebar",
                    symbolName: "sidebar.left",
                    accessibilityLabel: a11y.sidebarToggleLabel(),
                    toolTip: a11y.sidebarToggleHelp(isSidebarVisible: store.settings.showSidebar)
                )
            ],
            theme: theme
        )
        self.accountModeTagView = KeelTagView(
            text: status.accountModeBadgeText,
            tone: status.accountMode == .paper ? .warning : .danger,
            isCompact: true,
            theme: theme
        )
        self.displayModeControl = KeelSegmentedControl(
            segments: [
                KeelSegmentItem(
                    id: WorkspaceDisplayMode.list.rawValue,
                    symbolName: "list.bullet",
                    accessibilityLabel: a11y.displayModeLabel(.list),
                    toolTip: a11y.displayModeLabel(.list)
                ),
                KeelSegmentItem(
                    id: WorkspaceDisplayMode.gallery.rawValue,
                    symbolName: "square.grid.2x2",
                    accessibilityLabel: a11y.displayModeLabel(.gallery),
                    toolTip: a11y.displayModeLabel(.gallery)
                )
            ],
            selectedId: status.displayMode?.rawValue ?? WorkspaceDisplayMode.list.rawValue,
            visualStyle: .toolbarGlass,
            size: .medium,
            accessibilityLabel: "\(a11y.displayModeLabel(.list)), \(a11y.displayModeLabel(.gallery))",
            theme: theme
        )
        self.quickLookGroup = KeelGlassCapsuleGroup(
            items: [
                KeelGlassCapsuleItem(
                    id: "quickLook",
                    symbolName: "eye",
                    accessibilityLabel: a11y.quickLookLabel(),
                    toolTip: a11y.quickLookHelp(isOpen: status.isQuickLookOpen),
                    isToggled: status.isQuickLookOpen
                )
            ],
            theme: theme
        )
        self.backToTodayGroup = KeelGlassCapsuleGroup(
            items: [
                KeelGlassCapsuleItem(
                    id: "today",
                    title: status.backToTodayButtonTitle,
                    accessibilityLabel: a11y.backToTodayLabel(),
                    toolTip: a11y.backToTodayLabel()
                )
            ],
            prominence: .tintedPrimary,
            theme: theme
        )
        self.bellAndLockGroup = KeelGlassCapsuleGroup(
            items: Self.makeBellAndLockItems(store: store, status: status),
            theme: theme
        )
        self.searchField = KeelSearchField(
            placeholder: store.localizer.string("toolbar.searchPlaceholder"),
            shortcutHint: "\u{2318}K",
            accessibilityLabel: a11y.searchFieldLabel(),
            surfaceStyle: .toolbarGlass,
            theme: theme
        )

        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)

        addSubview(sidebarToggleGroup)
        addSubview(accountModeTagView)
        addSubview(displayModeControl)
        addSubview(quickLookGroup)
        addSubview(backToTodayGroup)
        addSubview(bellAndLockGroup)
        addSubview(searchField)

        wireActions()
        reloadFromStore()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    fileprivate var notifications: NotificationsViewModel? {
        didSet { reloadFromStore() }
    }

    private static func makeBellAndLockItems(
        store: KeelStore,
        status: ToolbarStatusSnapshot,
        bell: NotificationBell? = nil
    ) -> [KeelGlassCapsuleItem] {
        let a11y = store.accessibilityLabels
        let badge = status.notificationBadge
        let badgeText = badge.unreadCount > 0 ? "\(badge.unreadCount)" : nil
        let isBellOpen = (store.overlays.popover?.id == "notifications.bell")
        return [
            KeelGlassCapsuleItem(
                id: "bell",
                symbolName: bell?.isQuiet == true ? "bell.slash" : "bell",
                accessibilityLabel: a11y.notificationsBellLabel(badge: badge),
                toolTip: bell?.tooltip ?? a11y.notificationsBellLabel(badge: badge),
                badgeText: badgeText,
                badgeIsUrgent: badge.isUrgent,
                isToggled: isBellOpen
            ),
            KeelGlassCapsuleItem(
                id: "lock",
                symbolName: "lock",
                accessibilityLabel: a11y.lockButtonLabel(),
                toolTip: "\(a11y.lockButtonLabel()) (\u{2318}L)"
            )
        ]
    }

    private func wireActions() {
        sidebarToggleGroup.onSelect = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.sidebar)
            }
        }

        displayModeControl.onSelect = { [weak self] segId in
            guard let self else { return }
            let cmd: CommandId = (segId == WorkspaceDisplayMode.gallery.rawValue) ? .asGallery : .asList
            Task { @MainActor in
                _ = await self.store.dispatchCommand(cmd)
            }
        }

        quickLookGroup.onSelect = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.quickLook)
            }
        }

        backToTodayGroup.onSelect = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.today)
            }
        }

        bellAndLockGroup.onSelect = { [weak self] itemId in
            guard let self else { return }
            if itemId == "bell" {
                let rect = self.bellButtonAnchor(in: self.superview ?? self)
                let anchor = OverlayAnchorRect(
                    x: Double(rect.minX),
                    y: Double(rect.minY),
                    width: Double(rect.width),
                    height: Double(rect.height)
                )
                if let notifications = self.notifications {
                    notifications.togglePopover(anchor: anchor)
                } else {
                    self.store.togglePopover("notifications.bell", anchor: anchor)
                }
            } else if itemId == "lock" {
                Task { @MainActor in
                    _ = await self.store.dispatchCommand(.lock)
                }
            }
        }

        searchField.onTextChanged = { [weak self] query in
            guard let self else { return }
            if !query.isEmpty && self.store.overlays.popover?.id != "palette" {
                self.openCommandPalettePopover(argument: query)
            }
        }
        searchField.onSubmit = { [weak self] query in
            guard let self else { return }
            self.openCommandPalettePopover(argument: query)
        }
    }

    private func openCommandPalettePopover(argument: String?) {
        let rect = searchFieldAnchor(in: superview ?? self)
        let anchor = OverlayAnchorRect(
            x: Double(rect.minX),
            y: Double(rect.minY),
            width: Double(rect.width),
            height: Double(rect.height)
        )
        if store.overlays.popover?.id != "palette" {
            store.togglePopover("palette", anchor: anchor, argument: argument)
        }
    }

    public func bellButtonAnchor(in coordinateView: NSView) -> CGRect {
        if let localBtn = bellAndLockGroup.buttonRect(for: "bell") {
            return bellAndLockGroup.convert(localBtn, to: coordinateView)
        }
        return convert(bellAndLockGroup.frame, to: coordinateView)
    }

    public func searchFieldAnchor(in coordinateView: NSView) -> CGRect {
        convert(searchField.frame, to: coordinateView)
    }

    public func reloadFromStore() {
        let status = store.toolbarStatus
        let renderKey = ToolbarRenderKey(
            status: status,
            showSidebar: store.settings.showSidebar,
            language: store.localizer.language,
            bell: notifications?.bell,
            isBellOpen: store.overlays.popover?.id == "notifications.bell"
        )
        guard renderKey != lastRenderedToolbarKey else { return }
        lastRenderedToolbarKey = renderKey
        currentStatus = status
        let a11y = store.accessibilityLabels

        sidebarToggleGroup.items = [
            KeelGlassCapsuleItem(
                id: "sidebar",
                symbolName: "sidebar.left",
                accessibilityLabel: a11y.sidebarToggleLabel(),
                toolTip: a11y.sidebarToggleHelp(isSidebarVisible: store.settings.showSidebar)
            )
        ]

        accountModeTagView.model = KeelTagModel(
            text: status.accountModeBadgeText,
            tone: status.accountMode == .paper ? .warning : .danger,
            isCompact: true
        )

        if let mode = status.displayMode {
            displayModeControl.isHidden = false
            displayModeControl.selectedId = mode.rawValue
            displayModeControl.setAccessibilityLabel("\(a11y.displayModeLabel(.list)), \(a11y.displayModeLabel(.gallery))")
            displayModeControl.segments = [
                KeelSegmentItem(
                    id: WorkspaceDisplayMode.list.rawValue,
                    symbolName: "list.bullet",
                    accessibilityLabel: a11y.displayModeLabel(.list),
                    toolTip: a11y.displayModeLabel(.list)
                ),
                KeelSegmentItem(
                    id: WorkspaceDisplayMode.gallery.rawValue,
                    symbolName: "square.grid.2x2",
                    accessibilityLabel: a11y.displayModeLabel(.gallery),
                    toolTip: a11y.displayModeLabel(.gallery)
                )
            ]
        } else {
            displayModeControl.isHidden = true
        }

        quickLookGroup.items = [
            KeelGlassCapsuleItem(
                id: "quickLook",
                symbolName: "eye",
                accessibilityLabel: a11y.quickLookLabel(),
                toolTip: a11y.quickLookHelp(isOpen: status.isQuickLookOpen),
                isToggled: status.isQuickLookOpen
            )
        ]

        backToTodayGroup.isHidden = !status.showBackToTodayButton
        if status.showBackToTodayButton {
            backToTodayGroup.items = [
                KeelGlassCapsuleItem(
                    id: "today",
                    title: status.backToTodayButtonTitle,
                    accessibilityLabel: a11y.backToTodayLabel(),
                    toolTip: a11y.backToTodayLabel()
                )
            ]
        }

        bellAndLockGroup.items = Self.makeBellAndLockItems(store: store, status: status, bell: notifications?.bell)
        searchField.placeholder = store.localizer.string("toolbar.searchPlaceholder")

        needsLayout = true
        needsDisplay = true
    }

    override public func layout() {
        super.layout()
        let h = KeelMetrics.toolbarGroupHeight
        let y = (bounds.height - h) * 0.5
        let gap = KeelMetrics.toolbarGroupGap
        let sideVisible = store.settings.showSidebar

        // 1. Leading sidebar toggle capsule
        let sideToggleX: CGFloat = sideVisible ? max(96, sidebarWidth - 46) : 96
        sidebarToggleGroup.frame = CGRect(x: sideToggleX, y: y, width: 36, height: h)

        // 2. Center controls (`[List | Gallery]` + `[Eye]`)
        let eyeW: CGFloat = 36
        let modeW: CGFloat = displayModeControl.isHidden ? 0 : 76
        let centerTotalW = (modeW > 0 ? (modeW + gap) : 0) + eyeW
        let contentStartX = sideVisible ? sidebarWidth : 144
        // In a narrow window the middle gives way to the line about the account and the hours.
        let titleStartX: CGFloat = sideVisible ? (sidebarWidth + 18) : 148
        let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        let acctW = KeelTypography.measureSingleLine(currentStatus.accountId, font: subFont).width + 2
        let tagSize = accountModeTagView.intrinsicContentSize
        let subtitleW = KeelTypography.measureSingleLine(currentStatus.subtitleText, font: subFont).width + 2
        let idealCenterX = max(
            contentStartX + 180,
            (bounds.width + contentStartX - centerTotalW) * 0.5 - 40,
            titleStartX + acctW + 5 + tagSize.width + 5 + subtitleW + 12
        )

        // 3. Trailing cluster (`[Back to Today]?` + `[Bell + Lock]` + `[Search 168..232]`), ending 8 pt from right edge
        let bellLockW = bellAndLockGroup.intrinsicContentSize.width
        let todayW = backToTodayGroup.isHidden ? 0 : (backToTodayGroup.intrinsicContentSize.width + gap)
        let minSearchW: CGFloat = 168
        let maxSearchW: CGFloat = 232

        // Calculate available space to determine search width (`TOOLBAR-FIX.md`: search shrinks 232 -> 168 first)
        let fixedTrailingWithoutSearch = todayW + bellLockW + gap + 8
        let roomAfterCenter = bounds.width - (idealCenterX + centerTotalW + gap * 2) - fixedTrailingWithoutSearch
        let searchW = min(maxSearchW, max(minSearchW, roomAfterCenter))

        var trailCursor = bounds.width - 8
        trailCursor -= searchW
        searchField.frame = CGRect(x: trailCursor, y: y, width: searchW, height: h)

        trailCursor -= (gap + bellLockW)
        bellAndLockGroup.frame = CGRect(x: trailCursor, y: y, width: bellLockW, height: h)

        if !backToTodayGroup.isHidden {
            let tw = backToTodayGroup.intrinsicContentSize.width
            trailCursor -= (gap + tw)
            backToTodayGroup.frame = CGRect(x: trailCursor, y: y, width: tw, height: h)
        }

        let clampedCenterStart = min(idealCenterX, trailCursor - gap - centerTotalW)
        if !displayModeControl.isHidden {
            displayModeControl.frame = CGRect(x: clampedCenterStart, y: y, width: modeW, height: h)
            quickLookGroup.frame = CGRect(x: clampedCenterStart + modeW + gap, y: y, width: eyeW, height: h)
        } else {
            quickLookGroup.frame = CGRect(x: clampedCenterStart, y: y, width: eyeW, height: h)
        }

        // 4. Bare title & status subtitle block (`DU0000000` `PAPER` `· Regular hours, closes 4:00 PM ET`)
        let titleMaxX = max(titleStartX + 120, clampedCenterStart - 12)
        titleTextFrame = CGRect(x: titleStartX, y: 8, width: max(0, titleMaxX - titleStartX), height: 17)

        accountIdTextFrame = CGRect(x: titleStartX, y: 26, width: acctW, height: 16)

        accountModeTagView.frame = CGRect(
            x: accountIdTextFrame.maxX + 5,
            y: 26,
            width: tagSize.width,
            height: tagSize.height
        )

        let subX = accountModeTagView.frame.maxX + 5
        subtitleTextFrame = CGRect(
            x: subX,
            y: 26,
            width: max(0, titleMaxX - subX),
            height: 16
        )
    }

    /// The line after the account, whole where it fits. In a narrow window the shorter half stays: the day of a replay, or
    /// when the session ends without its name (`closes 4:00 PM ET`), because a time that is cut off says nothing.
    static func subtitle(of status: ToolbarStatusSnapshot, font: NSFont, width: CGFloat) -> String {
        func fits(_ text: String) -> Bool { KeelTypography.measureSingleLine(text, font: font).width <= width }
        guard !fits(status.subtitleText) else { return status.subtitleText }
        let session = status.sessionStatusText
        let shorter = status.replayStatusText
            ?? session.firstIndex { ",\u{FF0C}".contains($0) }.map { session[session.index(after: $0)...].trimmingCharacters(in: .whitespaces) }
        guard let shorter, fits("\u{00B7} \(shorter)") else { return status.subtitleText }
        return "\u{00B7} \(shorter)"
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Toolbar has NO bar background or bottom divider (`LIQUID-GLASS-RULES.md` §3, `MACOS27-MEASURED.md` §2).
        let inactiveAlpha: CGFloat = theme.isWindowInactive ? 0.50 : 1.0
        let titleColor = theme.text.withAlphaComponent(theme.text.alphaComponent * inactiveAlpha)
        let subColor = theme.muted.withAlphaComponent(theme.muted.alphaComponent * inactiveAlpha)
        KeelTypography.drawSingleLine(
            currentStatus.pageTitle,
            in: titleTextFrame,
            font: KeelTypography.font(.headline, emphasized: true, tabularDigits: false),
            color: titleColor,
            alignment: .left
        )

        let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        KeelTypography.drawSingleLine(
            currentStatus.accountId,
            in: accountIdTextFrame,
            font: subFont,
            color: subColor,
            alignment: .left
        )

        if subtitleTextFrame.width > 8 {
            KeelTypography.drawSingleLine(
                Self.subtitle(of: currentStatus, font: subFont, width: subtitleTextFrame.width),
                in: subtitleTextFrame,
                font: subFont,
                color: subColor,
                alignment: .left,
                lineBreakMode: .byTruncatingTail
            )
        }
    }
}
