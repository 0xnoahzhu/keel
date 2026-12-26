import AppKit
import KeelCore
import KeelDomain
import KeelUI

/// Programmatic `52 pt` toolbar controller (`PLAN.md` A01, `LIQUID-GLASS-RULES.md` §3,
/// `MACOS27-MEASURED.md` §2, `TOOLBAR-FIX.md`, `FEATURE-SPEC.md` §1, §8, §9.5).
///
/// Enforces all owner & Liquid Glass toolbar rules:
/// - Bare `DU0000000` + `PAPER`/`LIVE` tag + session status text with **no** green connection dot and **no** glass backing.
/// - **No** Settings gear button (`Keel › Settings…` / `⌘,` only).
/// - Three places (A60, the owner, 2026-12-23): on the left the sidebar button and the title with the account and the hours; the
///   search field in the middle of the window's content; at the right edge the bell and the lock, with `Back to Today` before them
///   while a day is replayed. The field gives way before the title does. The buttons of a page stand in the page.
/// - Every control stands on real macOS 27 Liquid Glass (`KeelGlassBody`), plain where there can be no glass (`A132`).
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

        observerToken = store.addObserver(isVisible: { [weak store, weak toolbarView] in
            guard let store else { return false }
            if store.isLocked || !store.isToolbarVisible {
                return toolbarView?.hasVisibleNotice == true
            }
            return true
        }) { [weak self] in
            self?.reloadFromStore()
        }
        reloadFromStore()
    }

    public func reloadFromStore() {
        toolbarView.reloadFromStore()
    }

    /// Swings only the bell icon without rotating its glass body or unread badge.
    public func swingBell() {
        toolbarView.swingBell()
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

    func accountTitleAnchor(in coordinateView: NSView) -> CGRect {
        toolbarView.accountTitleAnchor(in: coordinateView)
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
            sidebarToggleGroup.theme = theme
            accountTitle.theme = theme
            backToTodayGroup.theme = theme
            bellGroup.theme = theme
            noticeCapsule.theme = theme
            lockGroup.theme = theme
            searchField.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public let sidebarToggleGroup: KeelGlassCapsuleGroup
    /// The account under the title. With several accounts in the login its menu hangs below it.
    let accountTitle: AccountTitleView
    public var accountModeTagView: KeelTagView { accountTitle.tagView }
    public let backToTodayGroup: KeelGlassCapsuleGroup
    public let bellGroup: KeelGlassCapsuleGroup
    /// What Keel has to say comes out of the bell (A124).
    let noticeCapsule: NoticeCapsuleView
    /// Opens what an entry of the bell leads to.
    var onOpenEntry: ((String) -> Void)?
    /// Stands exactly where the lock screen has its way back in (`lockButtonFrame`).
    public let lockGroup: KeelGlassCapsuleGroup
    public let searchField: KeelSearchField

    private var currentStatus: ToolbarStatusSnapshot
    private var lastRenderedToolbarKey: ToolbarRenderKey?
    private var shownNotice: Notice?
    private var titleTextFrame: CGRect = .zero
    private var subtitleTextFrame: CGRect = .zero
    private var noticeAnchorX: CGFloat = 0
    private var noticeY: CGFloat = 0
    private var noticeHeight: CGFloat = KeelMetrics.toolbarGroupHeight

    var hasVisibleNotice: Bool { noticeCapsule.isVisibleOrAnimating }

    private struct ToolbarRenderKey: Equatable {
        let status: ToolbarStatusSnapshot
        let showSidebar: Bool
        let language: SupportedLanguage
        let bell: NotificationBell?
        let isBellOpen: Bool
        let isAccountOpen: Bool
        let isSearchOpen: Bool
        let isViewOnly: Bool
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
                    toolTip: a11y.sidebarToggleHelp(isSidebarVisible: store.isSidebarVisible)
                )
            ],
            theme: theme
        )
        self.accountTitle = AccountTitleView(theme: theme)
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
        self.bellGroup = KeelGlassCapsuleGroup(items: [Self.bellItem(store: store, status: status)], theme: theme)
        self.noticeCapsule = NoticeCapsuleView(theme: theme)
        self.lockGroup = KeelGlassCapsuleGroup(items: [Self.lockItem(store: store)], theme: theme)
        self.searchField = KeelSearchField(
            placeholder: store.localizer.string("toolbar.searchPlaceholder"),
            shortcutHint: "\u{2318}K",
            accessibilityLabel: a11y.searchFieldLabel(),
            surfaceStyle: .toolbar,
            theme: theme
        )

        super.init(frame: .zero)
        searchField.compactPlaceholder = store.localizer.string("shortcuts.search")
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)

        addSubview(sidebarToggleGroup)
        addSubview(accountTitle)
        addSubview(searchField)
        addSubview(backToTodayGroup)
        addSubview(noticeCapsule)
        addSubview(bellGroup)
        addSubview(lockGroup)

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

    private static func bellItem(store: KeelStore, status: ToolbarStatusSnapshot, bell: NotificationBell? = nil) -> KeelGlassCapsuleItem {
        let badge = status.notificationBadge
        let label = store.accessibilityLabels.notificationsBellLabel(badge: badge)
        return KeelGlassCapsuleItem(
            id: "bell",
            symbolName: bell?.isQuiet == true ? "bell.slash" : "bell",
            accessibilityLabel: label,
            toolTip: bell?.tooltip ?? label,
            badgeText: badge.unreadCount > 0 ? "\(badge.unreadCount)" : nil,
            badgeIsUrgent: badge.isUrgent,
            isToggled: store.overlays.popover?.id == "notifications.bell"
        )
    }

    /// The padlock is open here and shut on the lock screen, on the same spot.
    private static func lockItem(store: KeelStore) -> KeelGlassCapsuleItem {
        let label = store.accessibilityLabels.lockButtonLabel()
        return KeelGlassCapsuleItem(id: "lock", symbolName: "lock.open", accessibilityLabel: label, toolTip: "\(label) (\u{2318}L)")
    }

    private func wireActions() {
        sidebarToggleGroup.onSelect = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.sidebar)
            }
        }

        backToTodayGroup.onSelect = { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.today)
            }
        }

        bellGroup.onSelect = { [weak self] _ in
            guard let self else { return }
            self.onSelectBell?()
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
        }

        lockGroup.onSelect = { [weak self] _ in
            Task { @MainActor in _ = await self?.store.dispatchCommand(.lock) }
        }

        noticeCapsule.onHover = { [weak self] in self?.store.holdNotice($0) }
        noticeCapsule.onAct = { [weak self] notice in Task { @MainActor in await self?.store.perform(notice) } }
        noticeCapsule.onOpen = { [weak self] notice in
            Task { @MainActor in
                if let entry = await self?.store.open(notice) { self?.onOpenEntry?(entry) }
            }
        }
        noticeCapsule.onArrival = { [weak self] notice in
            self?.noticeCapsule.announce(notice)
            // A state that lasts comes out quietly.
            if !notice.stays { self?.swingBell() }
        }
        noticeCapsule.onSurfaceChange = { [weak self] in self?.syncBellGlass() }
        noticeCapsule.onMotionFrame = { [weak self] in self?.positionNoticeCapsule() }
        noticeCapsule.onClosed = { [weak self] in
            self?.syncBellGlass()
            self?.needsLayout = true
        }
        accountTitle.onViewOnly = { [weak self] in self?.store.openSettings(pane: .connection) }
        accountTitle.onPress = { [weak self] in self?.store.togglePopover(KeelStore.accountMenuId) }

        // The field and the palette are one thing: a click does what Command-K does, and the text is typed in the palette.
        searchField.onOpenPanel = { [weak self] in
            Task { @MainActor in _ = await self?.store.dispatchCommand(.search) }
        }
    }

    /// Swings only the icon of the bell, leaving its glass body and unread badge still: once for each message, so that the eye finds where
    /// it came from.
    public func swingBell() {
        bellGroup.swingItem(id: "bell")
    }

    /// Called when the user presses the toolbar bell button (so the window knows the popover is anchored to the bell, not Trade's alerts badge).
    var onSelectBell: (() -> Void)?

    public func bellButtonAnchor(in coordinateView: NSView) -> CGRect {
        if bellGroup.items.count == 1 {
            return convert(bellGroup.frame, to: coordinateView)
        }
        if let localBtn = bellGroup.buttonRect(for: "bell") {
            return bellGroup.convert(localBtn, to: coordinateView)
        }
        return convert(bellGroup.frame, to: coordinateView)
    }

    public func searchFieldAnchor(in coordinateView: NSView) -> CGRect {
        convert(searchField.frame, to: coordinateView)
    }

    func accountTitleAnchor(in coordinateView: NSView) -> CGRect {
        convert(accountTitle.frame, to: coordinateView)
    }

    public func reloadFromStore() {
        let status = store.toolbarStatus
        let renderKey = ToolbarRenderKey(
            status: status,
            showSidebar: store.isSidebarVisible,
            language: store.localizer.language,
            bell: notifications?.bell,
            isBellOpen: store.overlays.popover?.id == "notifications.bell",
            isAccountOpen: store.overlays.popover?.id == KeelStore.accountMenuId,
            isSearchOpen: store.overlays.popover?.id == "palette",
            isViewOnly: store.isViewOnlyTold
        )
        if renderKey != lastRenderedToolbarKey {
            lastRenderedToolbarKey = renderKey
            currentStatus = status
            let a11y = store.accessibilityLabels

            sidebarToggleGroup.items = [
                KeelGlassCapsuleItem(
                    id: "sidebar",
                    symbolName: "sidebar.left",
                    accessibilityLabel: a11y.sidebarToggleLabel(),
                    toolTip: a11y.sidebarToggleHelp(isSidebarVisible: store.isSidebarVisible)
                )
            ]

            accountTitle.show(status, isOpen: renderKey.isAccountOpen, isViewOnly: renderKey.isViewOnly, whyViewOnly: store.whyViewOnly, localizer: store.localizer)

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

            bellGroup.items = [Self.bellItem(store: store, status: status, bell: notifications?.bell)]
            lockGroup.items = [Self.lockItem(store: store)]
            // There is one field: while the search is open it is the first line of its panel, on the same place.
            searchField.isHidden = renderKey.isSearchOpen
            searchField.placeholder = store.localizer.string("toolbar.searchPlaceholder")
            searchField.compactPlaceholder = store.localizer.string("shortcuts.search")
            searchField.toolTip = "\(searchField.placeholder) (\u{2318}K)"

            needsLayout = true
            needsDisplay = true
        }

        let nextNotice = store.isLocked || !store.isToolbarVisible ? nil : store.notice
        let mustDismissNow = nextNotice == nil && noticeCapsule.isVisibleOrAnimating && (store.isLocked || !store.isToolbarVisible)
        if nextNotice != shownNotice || mustDismissNow {
            // By itself: a word that comes makes no button of the toolbar anew.
            shownNotice = nextNotice
            let animate = !OffscreenRenderer.isRenderingOffscreen && !store.isLocked && store.isToolbarVisible
            let metrics = bounds.width > 0 ? computeToolbarLayout(inWidth: bounds.width, noticeForRoom: nextNotice) : nil
            if let metrics {
                noticeAnchorX = metrics.noticeAnchorX
                noticeY = metrics.noticeY
                noticeHeight = metrics.noticeHeight
                noticeCapsule.isAttachedToBell = metrics.isNoticeAttachedToBell
                noticeCapsule.bellWidth = metrics.noticeBellWidth
            }
            noticeCapsule.show(nextNotice, inRoom: metrics?.noticeRoom, isAnimated: animate)
            syncBellGlass()
            needsLayout = true
            if bounds.width > 0 { layoutSubtreeIfNeeded() }
        } else {
            syncBellGlass()
        }
    }

    private func syncBellGlass() {
        let attached = backToTodayGroup.isHidden
        bellGroup.showsGlassBody = !(attached && noticeCapsule.showsCapsuleSurface)
    }

    private func positionNoticeCapsule() {
        guard bounds.width > 0 else { return }
        let w = noticeCapsule.currentWidth
        let targetFrame = CGRect(x: noticeAnchorX - w, y: noticeY, width: w, height: noticeHeight)
        if noticeCapsule.frame != targetFrame {
            noticeCapsule.frame = targetFrame
        }
    }

    private struct ToolbarLayoutMetrics {
        let sidebarToggleFrame: CGRect
        let lockFrame: CGRect
        let bellFrame: CGRect
        let backToTodayFrame: CGRect?
        let searchFrame: CGRect
        let titleTextFrame: CGRect
        let accountTitleFrame: CGRect
        let subtitleTextFrame: CGRect
        let isNoticeAttachedToBell: Bool
        let noticeBellWidth: CGFloat
        let noticeAnchorX: CGFloat
        let noticeY: CGFloat
        let noticeHeight: CGFloat
        let noticeRoom: CGFloat
    }

    /// Single source of truth for toolbar frames and available notice room so start width and settled layout width never drift apart.
    private func computeToolbarLayout(inWidth width: CGFloat, noticeForRoom: Notice?) -> ToolbarLayoutMetrics {
        let h = KeelMetrics.toolbarGroupHeight
        let y = (KeelMetrics.toolbarHeight - h) * 0.5
        let gap = KeelMetrics.toolbarGroupGap
        let sideVisible = store.isSidebarVisible

        // 1. The sidebar button and the title with the account and the hours
        let sideToggleX: CGFloat = sideVisible ? max(96, sidebarWidth - 48) : 96
        let sidebarToggleFrame = CGRect(x: sideToggleX, y: y, width: 36, height: h)
        let titleStartX: CGFloat = sideVisible ? sidebarWidth + 21 : 165

        // 2. At the right edge the lock, before it the bell, before that `Back to Today`
        let lockFrame = Self.lockButtonFrame(inWidth: width)
        let bellW = bellGroup.intrinsicContentSize.width
        let bellFrame = CGRect(x: lockFrame.minX - gap - bellW, y: y, width: bellW, height: h)
        var trailingStart = bellFrame.minX
        let backToTodayFrame: CGRect?
        if !backToTodayGroup.isHidden {
            let w = backToTodayGroup.intrinsicContentSize.width
            trailingStart -= gap + w
            backToTodayFrame = CGRect(x: trailingStart, y: y, width: w, height: h)
        } else {
            backToTodayFrame = nil
        }

        // 3. The search field in the middle of the content
        let accountSize = accountTitle.intrinsicContentSize
        let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
        // The line under the title gives way to the field, down to its shorter half: the field must not jump when a replay begins.
        let least = Self.shorterSubtitle(of: currentStatus) ?? currentStatus.subtitleText
        let subtitleW = KeelTypography.measureSingleLine(least, font: subFont).width + 2
        let accountW = max(0, accountSize.width - 5)
        let titleW = KeelTypography.measureSingleLine(
            currentStatus.pageTitle, font: KeelTypography.font(.title2, tabularDigits: false)
        ).width + 2
        var searchFrame = Self.searchFrame(
            contentStart: sideVisible ? sidebarWidth : 0,
            width: width,
            titleEnd: titleStartX + max(titleW, accountW + subtitleW),
            trailingStart: trailingStart,
            y: y,
            height: h
        )

        // The capsule takes what is free between the field and the bell. In a narrow window the field gives way to it while it is out.
        let isAttached = backToTodayGroup.isHidden
        let noticeBellWidth: CGFloat = isAttached ? bellW : 8
        let anchor = isAttached ? bellFrame.maxX : trailingStart - gap
        var room = anchor - searchFrame.maxX - Self.gapOfNotice
        if let noticeForRoom {
            let wish = min(
                noticeCapsule.width(for: noticeForRoom, inRoom: NoticeCapsuleView.widest, bellWidth: noticeBellWidth),
                NoticeCapsuleView.widest
            )
            if room < wish {
                let shrunkW = max(Self.narrowestSearch, searchFrame.width - (wish - room))
                searchFrame = CGRect(
                    x: searchFrame.minX, y: searchFrame.minY, width: min(searchFrame.width, shrunkW), height: searchFrame.height
                )
                room = anchor - searchFrame.maxX - Self.gapOfNotice
            }
        }

        // 4. The texts of the title, up to the field
        let titleMaxX = max(titleStartX, searchFrame.minX - 12)
        let titleFrame = CGRect(x: titleStartX, y: 6, width: max(0, titleMaxX - titleStartX), height: KeelTextStyle.title2.lineHeight)
        // The text begins under the title; the room around it lights up under the pointer.
        let accountFrame = CGRect(x: titleStartX - 5, y: 28, width: accountSize.width, height: accountSize.height)
        // As long as no account was ever named the hours stand there alone, without a gap before them.
        let subX = accountSize.width > 0 ? accountFrame.maxX : titleStartX
        let subtitleFrame = CGRect(x: subX, y: 29, width: max(0, titleMaxX - subX), height: 16)

        return ToolbarLayoutMetrics(
            sidebarToggleFrame: sidebarToggleFrame,
            lockFrame: lockFrame,
            bellFrame: bellFrame,
            backToTodayFrame: backToTodayFrame,
            searchFrame: searchFrame,
            titleTextFrame: titleFrame,
            accountTitleFrame: accountFrame,
            subtitleTextFrame: subtitleFrame,
            isNoticeAttachedToBell: isAttached,
            noticeBellWidth: noticeBellWidth,
            noticeAnchorX: anchor,
            noticeY: y,
            noticeHeight: h,
            noticeRoom: max(0, room)
        )
    }

    /// The Lock button in a window of this width, and at the same time the button that unlocks (`LockScreenCoverView`): one rectangle,
    /// so that somebody who has pressed one finds the other under the pointer (the owner, 2026-12-23).
    static func lockButtonFrame(inWidth width: CGFloat) -> CGRect {
        let side = KeelMetrics.toolbarGroupHeight
        return CGRect(x: width - KeelMetrics.toolbarGroupGap - side, y: (KeelMetrics.toolbarHeight - side) * 0.5, width: side, height: side)
    }

    /// The search field: in the middle of the window's content as long as it keeps `centeredSearchWidth` there; then it moves over to
    /// where the title leaves room; and only when it has shrunk to `narrowestSearch` does the title give way.
    static let widestSearch: CGFloat = 440
    static let centeredSearchWidth: CGFloat = 240
    static let narrowestSearch: CGFloat = 140

    static func searchFrame(contentStart: CGFloat, width: CGFloat, titleEnd: CGFloat, trailingStart: CGFloat, y: CGFloat, height: CGFloat) -> CGRect {
        let gap: CGFloat = 16
        let left = titleEnd + gap, right = trailingStart - gap
        let middle = ((contentStart + width) * 0.5).rounded()
        let centered = min(widestSearch, 2 * min(middle - left, right - middle))
        if centered >= centeredSearchWidth {
            return CGRect(x: middle - centered * 0.5, y: y, width: centered, height: height)
        }
        let w = min(centeredSearchWidth, max(narrowestSearch, right - left))
        return CGRect(x: min(max(middle - w * 0.5, left), right - w), y: y, width: w, height: height)
    }

    private static let gapOfNotice: CGFloat = 12

    /// Clicks made before this moment (uptime of the Mac) do not lock: they belong to the click that unlocked Keel.
    var refusesLockClicksBefore: TimeInterval {
        get { lockGroup.refusesClicksBefore }
        set { lockGroup.refusesClicksBefore = newValue }
    }

    override public func layout() {
        super.layout()
        let activeNotice = noticeCapsule.isVisibleOrAnimating ? (noticeCapsule.targetNotice ?? noticeCapsule.notice) : nil
        let metrics = computeToolbarLayout(inWidth: bounds.width, noticeForRoom: activeNotice)

        sidebarToggleGroup.frame = metrics.sidebarToggleFrame
        lockGroup.frame = metrics.lockFrame
        bellGroup.frame = metrics.bellFrame
        if let backFrame = metrics.backToTodayFrame {
            backToTodayGroup.frame = backFrame
        }
        searchField.frame = metrics.searchFrame

        noticeAnchorX = metrics.noticeAnchorX
        noticeY = metrics.noticeY
        noticeHeight = metrics.noticeHeight
        noticeCapsule.isAttachedToBell = metrics.isNoticeAttachedToBell
        noticeCapsule.bellWidth = metrics.noticeBellWidth

        if noticeCapsule.isVisibleOrAnimating {
            let fullWidth = noticeCapsule.width(inRoom: metrics.noticeRoom)
            noticeCapsule.updateTargetWidth(fullWidth)
            positionNoticeCapsule()
        }
        syncBellGlass()

        titleTextFrame = metrics.titleTextFrame
        accountTitle.frame = metrics.accountTitleFrame
        subtitleTextFrame = metrics.subtitleTextFrame
    }

    /// The line after the account, whole where it fits. In a narrow window the shorter half stays: the day of a replay, or
    /// when the session ends without its name (`closes 4:00 PM ET`), because a time that is cut off says nothing.
    static func subtitle(of status: ToolbarStatusSnapshot, font: NSFont, width: CGFloat) -> String {
        func fits(_ text: String) -> Bool { KeelTypography.fits(text, font: font, width: width) }
        guard !fits(status.subtitleText) else { return status.subtitleText }
        guard let shorter = shorterSubtitle(of: status), fits(shorter) else { return status.subtitleText }
        return shorter
    }

    private static func shorterSubtitle(of status: ToolbarStatusSnapshot) -> String? {
        let session = status.sessionStatusText
        let shorter = status.replayStatusText
            ?? session.firstIndex { ",\u{FF0C}".contains($0) }.map { session[session.index(after: $0)...].trimmingCharacters(in: .whitespaces) }
        // As long as no account was ever named there is nothing before the dot.
        return shorter.map { status.account == nil ? $0 : "\u{00B7} \($0)" }
    }

    override public func draw(_ dirtyRect: NSRect) {
        // Toolbar has NO bar background or bottom divider (`LIQUID-GLASS-RULES.md` §3, `MACOS27-MEASURED.md` §2).
        let inactiveAlpha: CGFloat = theme.isWindowInactive ? 0.50 : 1.0
        let titleColor = theme.text.withAlphaComponent(theme.text.alphaComponent * inactiveAlpha)
        let subColor = theme.muted.withAlphaComponent(theme.muted.alphaComponent * inactiveAlpha)
        KeelTypography.drawSingleLine(
            currentStatus.pageTitle,
            in: titleTextFrame,
            font: KeelTypography.font(.title2, tabularDigits: false),
            color: titleColor,
            alignment: .left
        )

        let subFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: true)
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
