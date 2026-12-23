import AppKit
import KeelCore
import KeelDomain
import KeelUI

// MARK: - Display Models for Quote Header, Toolbar, & Interval Popover

public struct TradeQuoteHeaderDisplayModel: Sendable, Hashable {
    public let symbol: String
    public let name: String
    public let lastText: String
    public let changeText: String
    public let changePercentText: String
    public let directionArrow: String
    public let tone: SemanticValueTone
    public let sessionTag: String?
    public let extendedCloseComparisonLine: String?
    public let lastTradeTimestampText: String
    public let hasOrderBookQuote: Bool
    public let bidAskText: String?
    public let bidAskSizesText: String?
    public let dayRangeText: String
    public let volumeText: String?
    public let isDelayed: Bool
    public let isFrozen: Bool
    public let frozenText: String?
    public let isReadOnlyIndex: Bool
    public let readOnlyIndexExplanation: String?
    public let proxyETFSymbol: String?
    public let isBuyEnabled: Bool
    public let buyDisabledReason: String?
    public let isSellEnabled: Bool
    public let sellDisabledReason: String?
    public let isOptionsEnabled: Bool
    public let optionsDisabledReason: String?
    public let isAlertEnabled: Bool
    public let alertDisabledReason: String?
    public let activeAlertCount: Int
    public let activeAlertBadgeText: String?
    public let activeAlertBadgeTooltip: String?
    /// What the last price, the session and Frozen say when they are asked.
    public var lastTradeTooltip: String?
    public var sessionTooltip: String?
    public var frozenTooltip: String?

    public init(
        symbol: String,
        name: String,
        lastText: String,
        changeText: String,
        changePercentText: String,
        directionArrow: String,
        tone: SemanticValueTone,
        sessionTag: String?,
        extendedCloseComparisonLine: String?,
        lastTradeTimestampText: String,
        hasOrderBookQuote: Bool,
        bidAskText: String?,
        bidAskSizesText: String?,
        dayRangeText: String,
        volumeText: String?,
        isDelayed: Bool,
        isFrozen: Bool,
        frozenText: String?,
        isReadOnlyIndex: Bool,
        readOnlyIndexExplanation: String?,
        proxyETFSymbol: String?,
        isBuyEnabled: Bool,
        buyDisabledReason: String?,
        isSellEnabled: Bool,
        sellDisabledReason: String?,
        isOptionsEnabled: Bool,
        optionsDisabledReason: String?,
        isAlertEnabled: Bool,
        alertDisabledReason: String?,
        activeAlertCount: Int,
        activeAlertBadgeText: String?,
        activeAlertBadgeTooltip: String?
    ) {
        self.symbol = symbol
        self.name = name
        self.lastText = lastText
        self.changeText = changeText
        self.changePercentText = changePercentText
        self.directionArrow = directionArrow
        self.tone = tone
        self.sessionTag = sessionTag
        self.extendedCloseComparisonLine = extendedCloseComparisonLine
        self.lastTradeTimestampText = lastTradeTimestampText
        self.hasOrderBookQuote = hasOrderBookQuote
        self.bidAskText = bidAskText
        self.bidAskSizesText = bidAskSizesText
        self.dayRangeText = dayRangeText
        self.volumeText = volumeText
        self.isDelayed = isDelayed
        self.isFrozen = isFrozen
        self.frozenText = frozenText
        self.isReadOnlyIndex = isReadOnlyIndex
        self.readOnlyIndexExplanation = readOnlyIndexExplanation
        self.proxyETFSymbol = proxyETFSymbol
        self.isBuyEnabled = isBuyEnabled
        self.buyDisabledReason = buyDisabledReason
        self.isSellEnabled = isSellEnabled
        self.sellDisabledReason = sellDisabledReason
        self.isOptionsEnabled = isOptionsEnabled
        self.optionsDisabledReason = optionsDisabledReason
        self.isAlertEnabled = isAlertEnabled
        self.alertDisabledReason = alertDisabledReason
        self.activeAlertCount = activeAlertCount
        self.activeAlertBadgeText = activeAlertBadgeText
        self.activeAlertBadgeTooltip = activeAlertBadgeTooltip
    }

    public init(_ vm: TradeQuoteHeaderViewModel) {
        self.init(
            symbol: vm.symbol,
            name: vm.name,
            lastText: vm.lastText,
            changeText: vm.changeText,
            changePercentText: vm.changePercentText,
            directionArrow: vm.directionArrow,
            tone: vm.tone,
            sessionTag: vm.sessionTag,
            extendedCloseComparisonLine: vm.extendedCloseComparisonLine,
            lastTradeTimestampText: vm.lastTradeTimestampText,
            hasOrderBookQuote: vm.hasOrderBookQuote,
            bidAskText: vm.bidAskText,
            bidAskSizesText: vm.bidAskSizesText,
            dayRangeText: vm.dayRangeText,
            volumeText: vm.volumeText,
            isDelayed: vm.isDelayed,
            isFrozen: vm.isFrozen,
            frozenText: vm.frozenText,
            isReadOnlyIndex: vm.isReadOnlyIndex,
            readOnlyIndexExplanation: vm.readOnlyIndexExplanation,
            proxyETFSymbol: vm.proxyETFSymbol,
            isBuyEnabled: vm.buyButton?.isEnabled ?? true,
            buyDisabledReason: vm.buyButton?.disabledReason,
            isSellEnabled: vm.sellButton?.isEnabled ?? true,
            sellDisabledReason: vm.sellButton?.disabledReason,
            isOptionsEnabled: vm.optionsButton.isEnabled,
            optionsDisabledReason: vm.optionsButton.disabledReason,
            isAlertEnabled: vm.newAlertButton.isEnabled,
            alertDisabledReason: vm.newAlertButton.disabledReason,
            activeAlertCount: vm.activeAlertCount,
            activeAlertBadgeText: vm.activeAlertBadgeText,
            activeAlertBadgeTooltip: vm.activeAlertBadgeTooltip
        )
        (lastTradeTooltip, sessionTooltip, frozenTooltip) = (vm.lastTradeTooltip, vm.sessionTooltip, vm.frozenTooltip)
    }
}

public struct ChartPinnedChipDisplayItem: Sendable, Hashable, Identifiable {
    public let id: String
    public let shortLabel: String
    public let tooltip: String
    public let isSelected: Bool
    /// False for bars that IB does not have; the tooltip says why.
    public let isAvailable: Bool

    public init(id: String, shortLabel: String, tooltip: String, isSelected: Bool, isAvailable: Bool = true) {
        self.id = id
        self.shortLabel = shortLabel
        self.tooltip = tooltip
        self.isSelected = isSelected
        self.isAvailable = isAvailable
    }
}

public struct ChartIntervalGroupDisplayModel: Sendable, Hashable, Identifiable {
    public struct Item: Sendable, Hashable, Identifiable {
        public let id: String
        public let shortLabel: String
        public let longLabel: String
        public let isSelected: Bool
        public let isPinned: Bool
        public let pinStarTooltip: String
        /// Why IB has no such bars of the contract on the chart; nil when it has them.
        public let unavailableReason: String?

        public init(
            id: String,
            shortLabel: String,
            longLabel: String,
            isSelected: Bool,
            isPinned: Bool,
            pinStarTooltip: String,
            unavailableReason: String? = nil
        ) {
            self.id = id
            self.shortLabel = shortLabel
            self.longLabel = longLabel
            self.isSelected = isSelected
            self.isPinned = isPinned
            self.pinStarTooltip = pinStarTooltip
            self.unavailableReason = unavailableReason
        }
    }

    public var id: String { title }
    public let title: String
    public let footnote: String?
    public let items: [Item]

    public init(title: String, footnote: String?, items: [Item]) {
        self.title = title
        self.footnote = footnote
        self.items = items
    }

    @MainActor
    public static func buildGroups(from store: KeelStore) -> [ChartIntervalGroupDisplayModel] {
        let loc = store.localizer
        let inst = store.tradeChartState.instance()
        let activeSpec = ChartIntervalCatalog.spec(for: inst.intervalId)
        let pinnedIds = store.tradeChartState.pinnedIntervals
        let contract = store.chartContract(forSymbol: store.navigation.activeSymbol)
        return ChartIntervalGroupId.allCases.map { g in
            let items = ChartIntervalCatalog.all.filter { $0.group == g }.map { s in
                let pinned = pinnedIds.contains(s.id)
                return Item(
                    id: s.id,
                    shortLabel: s.localizedShortLabel(using: loc),
                    longLabel: s.localizedLongLabel(using: loc),
                    isSelected: s.id == activeSpec.id,
                    isPinned: pinned,
                    pinStarTooltip: loc.format(pinned ? "trade.unpinIntervalTip" : "trade.pinIntervalTip", s.localizedLongLabel(using: loc)),
                    unavailableReason: store.chartIntervalRefusal(s.barInterval, for: contract)
                )
            }
            return ChartIntervalGroupDisplayModel(title: g.localizedTitle(using: loc), footnote: g.footnote(using: loc), items: items)
        }
    }
}

public struct ChartToolbarDisplayModel: Sendable, Hashable {
    public let activeIntervalId: String
    public let activeIntervalShortLabel: String
    public let pinnedChips: [ChartPinnedChipDisplayItem]
    public let moreButtonLabel: String
    public let isMoreIntervalActive: Bool
    public let activeTool: ActiveChartTool?
    public let toolBannerText: String?
    public let isExtendedHoursEnabled: Bool
    public let extendedHoursTooltip: String
    public let isReplaying: Bool
    public let replayBadgeText: String?

    public init(
        activeIntervalId: String,
        activeIntervalShortLabel: String,
        pinnedChips: [ChartPinnedChipDisplayItem],
        moreButtonLabel: String,
        isMoreIntervalActive: Bool,
        activeTool: ActiveChartTool?,
        toolBannerText: String?,
        isExtendedHoursEnabled: Bool,
        extendedHoursTooltip: String,
        isReplaying: Bool,
        replayBadgeText: String?
    ) {
        self.activeIntervalId = activeIntervalId
        self.activeIntervalShortLabel = activeIntervalShortLabel
        self.pinnedChips = pinnedChips
        self.moreButtonLabel = moreButtonLabel
        self.isMoreIntervalActive = isMoreIntervalActive
        self.activeTool = activeTool
        self.toolBannerText = toolBannerText
        self.isExtendedHoursEnabled = isExtendedHoursEnabled
        self.extendedHoursTooltip = extendedHoursTooltip
        self.isReplaying = isReplaying
        self.replayBadgeText = replayBadgeText
    }

    public init(_ vm: TradeChartToolbarViewModel) {
        self.init(
            activeIntervalId: vm.activeIntervalId,
            activeIntervalShortLabel: vm.activeIntervalShortLabel,
            pinnedChips: vm.pinnedChips.map {
                ChartPinnedChipDisplayItem(
                    id: $0.id,
                    shortLabel: $0.shortLabel,
                    tooltip: $0.tooltip,
                    isSelected: $0.isSelected,
                    isAvailable: $0.unavailableReason == nil
                )
            },
            moreButtonLabel: vm.moreButtonLabel,
            isMoreIntervalActive: vm.isMoreIntervalActive,
            activeTool: vm.activeTool,
            toolBannerText: vm.toolBannerText,
            isExtendedHoursEnabled: vm.isExtendedHoursEnabled,
            extendedHoursTooltip: vm.extendedHoursTooltip,
            isReplaying: vm.isReplaying,
            replayBadgeText: vm.replayBadgeText
        )
    }
}

// MARK: - Trade Quote Header View (`44 pt`, `chart.html` `.ch-head`, `chart.css`)

/// `44 pt` live/replayed quote header at the top of the `Trade` page (`PLAN.md` A03, `FEATURE-SPEC.md` §3, `chart.html` `.ch-head`).
@MainActor
public final class TradeQuoteHeaderView: KeelFlippedView, KeelThemeable {
    public static let headerHeight: CGFloat = 44

    public let store: KeelStore

    public var displayModel: TradeQuoteHeaderDisplayModel? {
        didSet {
            syncButtonsFromViewModel()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var isDockedPeekOpen: Bool = false {
        didSet {
            if isDockedPeekOpen != oldValue {
                syncButtonsFromViewModel()
                needsDisplay = true
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            buyButton.theme = theme
            sellButton.theme = theme
            optionsButton.theme = theme
            showProxyButton.theme = theme
            alertButton.theme = theme
            alertCountButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public let buyButton: KeelButton
    public let sellButton: KeelButton
    public let optionsButton: KeelButton
    public let showProxyButton: KeelButton
    public let alertButton: TradeAlertHeaderButton
    public let alertCountButton: TradeAlertCountHeaderButton
    /// The number beside `Alert…`: shows the alerts of this symbol, at the place given in the window's coordinates.
    public var onShowAlerts: ((_ symbol: String?, _ anchor: OverlayAnchorRect) -> Void)?

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let loc = store.localizer
        self.buyButton = KeelButton(
            title: loc.string("trade.buy"),
            role: .buy,
            size: .small,
            theme: theme
        )
        self.sellButton = KeelButton(
            title: loc.string("trade.sell"),
            role: .sell,
            size: .small,
            theme: theme
        )
        self.optionsButton = KeelButton(
            title: loc.string("trade.options"),
            role: .standard,
            size: .small,
            theme: theme
        )
        self.showProxyButton = KeelButton(
            title: "",
            role: .standard,
            size: .small,
            theme: theme
        )
        self.alertButton = TradeAlertHeaderButton(
            title: loc.string("trade.alertButton"),
            theme: theme
        )
        self.alertCountButton = TradeAlertCountHeaderButton(
            countText: "1",
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.group)

        addSubview(buyButton)
        addSubview(sellButton)
        addSubview(optionsButton)
        addSubview(showProxyButton)
        addSubview(alertButton)
        addSubview(alertCountButton)

        buyButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.buy)
            }
        }
        sellButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.sell)
            }
        }
        optionsButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.chain)
            }
        }
        showProxyButton.onAction = { [weak self] in
            guard let self, let proxy = self.displayModel?.proxyETFSymbol, !proxy.isEmpty else { return }
            Task { @MainActor in
                await self.store.selectSymbol(proxy, page: .trade, tradeSubView: .chart)
            }
        }
        alertButton.onAction = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                _ = await self.store.dispatchCommand(.alert)
            }
        }
        alertCountButton.onAction = { [weak self] in
            guard let self else { return }
            self.onShowAlerts?(self.displayModel?.symbol, PageOverlaySupport.anchor(for: self.alertCountButton.frame, of: self))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func syncButtonsFromViewModel() {
        let loc = store.localizer
        buyButton.title = loc.string("trade.buy")
        sellButton.title = loc.string("trade.sell")
        optionsButton.title = loc.string("trade.options")
        alertButton.title = loc.string("trade.alertButton")

        guard let vm = displayModel else {
            buyButton.isHidden = true
            sellButton.isHidden = true
            optionsButton.isHidden = true
            showProxyButton.isHidden = true
            alertButton.isHidden = true
            alertCountButton.isHidden = true
            return
        }

        let standing = vm.isFrozen ? vm.frozenText.map { " \($0)" } ?? "" : ""
        setAccessibilityLabel("\(vm.symbol) \(vm.name) \(vm.lastText) \(vm.changeText) \(vm.changePercentText)\(standing)")

        if vm.isReadOnlyIndex {
            buyButton.isHidden = true
            sellButton.isHidden = true
            optionsButton.isHidden = true
            if let proxy = vm.proxyETFSymbol, !proxy.isEmpty {
                showProxyButton.title = loc.format("trade.showProxy", proxy)
                showProxyButton.isHidden = false
            } else {
                showProxyButton.isHidden = true
            }
        } else {
            showProxyButton.isHidden = true
            buyButton.isHidden = false
            sellButton.isHidden = false
            optionsButton.isHidden = false

            buyButton.isEnabled = vm.isBuyEnabled
            buyButton.disabledReason = vm.buyDisabledReason
            sellButton.isEnabled = vm.isSellEnabled
            sellButton.disabledReason = vm.sellDisabledReason
            optionsButton.isEnabled = vm.isOptionsEnabled
            optionsButton.disabledReason = vm.optionsDisabledReason
        }

        alertButton.isHidden = false
        alertButton.isEnabled = vm.isAlertEnabled
        alertButton.disabledReason = vm.alertDisabledReason

        if let badge = vm.activeAlertBadgeText, vm.activeAlertCount > 0 {
            alertCountButton.countText = badge
            alertCountButton.toolTip = vm.activeAlertBadgeTooltip
            alertCountButton.isHidden = false
        } else {
            alertCountButton.isHidden = true
        }

        // Beside the preview panel, which has `Open SPY`, the room goes to the sentence that says why nothing can be bought.
        if vm.isReadOnlyIndex, isDockedPeekOpen {
            showProxyButton.isHidden = true
            alertButton.isHidden = !vm.isAlertEnabled
        }
    }

    private var trailingControlsStartX: CGFloat {
        var cursorX = bounds.width - 12
        let buttons: [NSView] = [alertCountButton, alertButton, showProxyButton, optionsButton, sellButton, buyButton]
        var placedAny = false
        for v in buttons where !v.isHidden {
            let s = v.intrinsicContentSize
            if placedAny {
                cursorX -= (v === alertButton && !alertCountButton.isHidden) ? 3 : 6
            }
            cursorX -= s.width
            placedAny = true
        }
        return cursorX
    }

    override public func layout() {
        super.layout()
        let cy = bounds.height * 0.5
        var cursorX = bounds.width - 12

        if !alertCountButton.isHidden {
            let s = alertCountButton.intrinsicContentSize
            cursorX -= s.width
            alertCountButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= 3
        }
        if !alertButton.isHidden {
            let s = alertButton.intrinsicContentSize
            cursorX -= s.width
            alertButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= 6
        }
        if !showProxyButton.isHidden {
            let s = showProxyButton.intrinsicContentSize
            cursorX -= s.width
            showProxyButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= 6
        }
        if !optionsButton.isHidden {
            let s = optionsButton.intrinsicContentSize
            cursorX -= s.width
            optionsButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= 6
        }
        if !sellButton.isHidden {
            let s = sellButton.intrinsicContentSize
            cursorX -= s.width
            sellButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
            cursorX -= 6
        }
        if !buyButton.isHidden {
            let s = buyButton.intrinsicContentSize
            cursorX -= s.width
            buyButton.frame = CGRect(x: cursorX, y: cy - s.height * 0.5, width: s.width, height: s.height)
        }
    }

    // MARK: - Tool Tips

    /// Where the figures stand that explain themselves, as they were drawn last.
    private var tips: [(rect: CGRect, text: String)] = []
    private var tipArea: NSTrackingArea?

    private func addTip(_ text: String?, from start: CGFloat, to end: CGFloat) {
        if let text, !text.isEmpty { tips.append((CGRect(x: start, y: 0, width: end - start, height: bounds.height), text)) }
    }

    override public func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tipArea { removeTrackingArea(tipArea) }
        let area = KeelTrackingArea(
            rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tipArea = area
    }

    override public func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let text = tips.first { $0.rect.contains(point) }?.text
        if toolTip != text { toolTip = text }
    }

    override public func mouseExited(with event: NSEvent) {
        toolTip = nil
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
        tips = []

        guard let vm = displayModel, bounds.width > 80, bounds.height > 0 else { return }
        let loc = store.localizer
        let h = bounds.height
        let maxContentX = max(120, trailingControlsStartX - 12)

        var x: CGFloat = 12

        // 1. Symbol + Company Name (`max-width: 220 pt`)
        let symFont = KeelTypography.systemFont(ofSize: 16, weight: .bold, tabularDigits: false)
        let nameFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let symW = ceil(KeelTypography.measureSingleLine(vm.symbol, font: symFont).width) + 2
        KeelTypography.drawSingleLine(vm.symbol, in: CGRect(x: x, y: 0, width: symW, height: h), font: symFont, color: theme.text, alignment: .left)
        x += symW + 6

        let maxNameW = max(0, min(220 - symW - 6, maxContentX - x - 140))
        if maxNameW >= 32, !vm.name.isEmpty {
            let measuredNameW = min(maxNameW, ceil(KeelTypography.measureSingleLine(vm.name, font: nameFont).width) + 2)
            KeelTypography.drawSingleLine(vm.name, in: CGRect(x: x, y: 1, width: measuredNameW, height: h - 1), font: nameFont, color: theme.muted, alignment: .left)
            x += measuredNameW + 12
        } else {
            x += 6
        }

        // 2. Live Price (`20 pt` semibold tabular) + Arrow & Signed Change
        let lastFont = KeelTypography.systemFont(ofSize: 20, weight: .semibold, tabularDigits: true)
        let lastW = ceil(KeelTypography.measureSingleLine(vm.lastText, font: lastFont).width) + 2
        let lastColor = vm.isFrozen ? theme.muted : theme.text
        KeelTypography.drawSingleLine(vm.lastText, in: CGRect(x: x, y: 0, width: lastW, height: h), font: lastFont, color: lastColor, alignment: .left)
        addTip(vm.lastTradeTooltip, from: x, to: x + lastW)
        x += lastW + 8

        let chgColor: NSColor
        switch vm.tone {
        case .positive: chgColor = theme.rise
        case .negative: chgColor = theme.fall
        case .neutral, .warning, .critical: chgColor = theme.muted
        }
        let arrFont = KeelTypography.systemFont(ofSize: 9.5, weight: .bold, tabularDigits: false)
        let chgFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: true)
        let arrW = ceil(KeelTypography.measureSingleLine(vm.directionArrow, font: arrFont).width) + 2
        KeelTypography.drawSingleLine(vm.directionArrow, in: CGRect(x: x, y: 2, width: arrW, height: h - 2), font: arrFont, color: chgColor, alignment: .left)
        x += arrW + 3

        let deltaStr = "\(vm.changeText) \(vm.changePercentText)"
        let deltaW = ceil(KeelTypography.measureSingleLine(deltaStr, font: chgFont).width) + 2
        KeelTypography.drawSingleLine(deltaStr, in: CGRect(x: x, y: 1, width: deltaW, height: h - 1), font: chgFont, color: chgColor, alignment: .left)
        x += deltaW + 12

        // 3. Status badges (`Session`, `Delayed 15–20 min`, `Frozen`)
        func drawBadge(_ text: String, tone: KeelTagTone, tip: String? = nil) {
            let tagModel = KeelTagModel(text: text, tone: tone, isCompact: false)
            let size = KeelTagView.measuredSize(for: tagModel)
            guard x + size.width <= maxContentX else { return }
            let rect = CGRect(x: x, y: (h - size.height) * 0.5, width: size.width, height: size.height)
            KeelTagView.draw(model: tagModel, in: rect, theme: theme)
            addTip(tip, from: rect.minX, to: rect.maxX)
            x += size.width + 6
        }

        if let ses = vm.sessionTag, !ses.isEmpty {
            drawBadge(ses, tone: .info, tip: vm.sessionTooltip)
        }
        if vm.isDelayed {
            drawBadge(loc.string("trade.delayedBadge"), tone: .warning)
        }
        if vm.isFrozen, let frozenText = vm.frozenText, !frozenText.isEmpty {
            drawBadge(frozenText, tone: .warning, tip: vm.frozenTooltip)
        }
        x += 6

        // 4. Read-only index explanation or quote figures (`Bid × Ask`, `Range`, `Vol`)
        if vm.isReadOnlyIndex, let idxText = vm.readOnlyIndexExplanation, !idxText.isEmpty {
            let availW = max(0, maxContentX - x)
            if availW >= 80 {
                let font = KeelTypography.font(.callout, tabularDigits: false)
                let lines = KeelTypography.inTwoLines(idxText, font: font, width: availW)
                let lineHeight: CGFloat = 15
                for (index, line) in lines.enumerated() {
                    let top = (h - lineHeight * CGFloat(lines.count)) * 0.5 + CGFloat(index) * lineHeight
                    KeelTypography.drawSingleLine(
                        line,
                        in: lines.count == 1 ? CGRect(x: x, y: 0, width: availW, height: h) : CGRect(x: x, y: top, width: availW, height: lineHeight),
                        font: font,
                        color: theme.muted,
                        alignment: lines.count == 1 ? .right : .left
                    )
                }
            }
            return
        }

        guard !isDockedPeekOpen else { return }

        let statLabelFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: false)
        let statNumFont = KeelTypography.systemFont(ofSize: 12.5, weight: .regular, tabularDigits: true)

        if let extLine = vm.extendedCloseComparisonLine, !extLine.isEmpty {
            let ew = ceil(KeelTypography.measureSingleLine(extLine, font: statNumFont).width) + 2
            if x + ew <= maxContentX {
                KeelTypography.drawSingleLine(extLine, in: CGRect(x: x, y: 1, width: ew, height: h - 1), font: statNumFont, color: theme.text, alignment: .left)
                addTip(vm.sessionTooltip, from: x, to: x + ew)
                x += ew + 12
            }
        }

        if vm.hasOrderBookQuote, let bidAsk = vm.bidAskText {
            let lbl = loc.string("trade.bidAskLabel")
            let lw = ceil(KeelTypography.measureSingleLine(lbl, font: statLabelFont).width)
            let bw = ceil(KeelTypography.measureSingleLine(bidAsk, font: statNumFont).width)
            let szStr = vm.bidAskSizesText ?? ""
            let sw = szStr.isEmpty ? 0 : (ceil(KeelTypography.measureSingleLine(szStr, font: statNumFont).width) + 4)
            if x + lw + 4 + bw + sw <= maxContentX {
                KeelTypography.drawSingleLine(lbl, in: CGRect(x: x, y: 1, width: lw + 2, height: h - 1), font: statLabelFont, color: theme.muted, alignment: .left)
                x += lw + 4
                KeelTypography.drawSingleLine(bidAsk, in: CGRect(x: x, y: 1, width: bw + 2, height: h - 1), font: statNumFont, color: theme.text, alignment: .left)
                x += bw
                if !szStr.isEmpty {
                    x += 4
                    KeelTypography.drawSingleLine(szStr, in: CGRect(x: x, y: 1, width: sw, height: h - 1), font: statNumFont, color: theme.muted, alignment: .left)
                    x += sw - 4
                }
                x += 12
            }
        }

        let rangeLbl = loc.string("trade.rangeLabel")
        let rlw = ceil(KeelTypography.measureSingleLine(rangeLbl, font: statLabelFont).width)
        let rvw = ceil(KeelTypography.measureSingleLine(vm.dayRangeText, font: statNumFont).width)
        if x + rlw + 4 + rvw <= maxContentX {
            KeelTypography.drawSingleLine(rangeLbl, in: CGRect(x: x, y: 1, width: rlw + 2, height: h - 1), font: statLabelFont, color: theme.muted, alignment: .left)
            x += rlw + 4
            KeelTypography.drawSingleLine(vm.dayRangeText, in: CGRect(x: x, y: 1, width: rvw + 2, height: h - 1), font: statNumFont, color: theme.text, alignment: .left)
            x += rvw + 12
        }

        if let volText = vm.volumeText, !volText.isEmpty {
            let volLbl = loc.string("trade.volLabel")
            let vlw = ceil(KeelTypography.measureSingleLine(volLbl, font: statLabelFont).width)
            let vvw = ceil(KeelTypography.measureSingleLine(volText, font: statNumFont).width)
            if x + vlw + 4 + vvw <= maxContentX {
                KeelTypography.drawSingleLine(volLbl, in: CGRect(x: x, y: 1, width: vlw + 2, height: h - 1), font: statLabelFont, color: theme.muted, alignment: .left)
                x += vlw + 4
                KeelTypography.drawSingleLine(volText, in: CGRect(x: x, y: 1, width: vvw + 2, height: h - 1), font: statNumFont, color: theme.text, alignment: .left)
                x += vvw + 12
            }
        }

        if !vm.lastTradeTimestampText.isEmpty {
            let tw = ceil(KeelTypography.measureSingleLine(vm.lastTradeTimestampText, font: statNumFont).width)
            if x + tw <= maxContentX {
                KeelTypography.drawSingleLine(vm.lastTradeTimestampText, in: CGRect(x: x, y: 1, width: tw + 2, height: h - 1), font: statNumFont, color: theme.muted, alignment: .left)
            }
        }
    }
}

/// Bordered small `Alert…` button carrying an amber bell icon (`chart.css` `.ch-alert .ic { color: var(--warn) }`).
@MainActor
public final class TradeAlertHeaderButton: KeelFlippedView, KeelThemeable {
    public var title: String {
        didSet {
            setAccessibilityLabel(title)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isEnabled: Bool = true {
        didSet { needsDisplay = true }
    }

    public var disabledReason: String? {
        didSet { toolTip = !isEnabled ? disabledReason : nil }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onAction: (() -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    public init(title: String, theme: KeelTheme = .default) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false)
        let tw = KeelTypography.measureSingleLine(title, font: font).width
        return NSSize(width: ceil(tw + 32), height: 24)
    }

    override public func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onAction?()
        return true
    }

    override public func updateTrackingAreas() {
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

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        onAction?()
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let alpha: CGFloat = isEnabled ? 1.0 : 0.45
        KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.controlFill.withAlphaComponent(alpha))
        if isHovered && isEnabled {
            KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.hoverOverlay)
        }
        KeelDrawing.strokeRoundedRect(rect, radius: 6, lineWidth: 1.0, color: theme.line.withAlphaComponent(alpha))

        let iconBox = CGRect(x: 7, y: rect.midY - 6, width: 12, height: 12)
        KeelDrawing.drawSymbol(named: "bell", in: iconBox, pointSize: 11, weight: .medium, color: theme.warning.withAlphaComponent(alpha))

        let font = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: false)
        let textRect = CGRect(x: 22, y: 0, width: max(0, rect.width - 28), height: rect.height)
        KeelTypography.drawSingleLine(title, in: textRect, font: font, color: theme.text.withAlphaComponent(alpha), alignment: .center)
    }
}

/// Compact amber-numeral alert count button right next to `Alert…` (`chart.css` `.ch-aln`).
@MainActor
public final class TradeAlertCountHeaderButton: KeelFlippedView, KeelThemeable {
    public var countText: String {
        didSet {
            setAccessibilityLabel(countText)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onAction: (() -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    public init(countText: String, theme: KeelTheme = .default) {
        self.countText = countText
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(countText)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true)
        let tw = KeelTypography.measureSingleLine(countText, font: font).width
        return NSSize(width: max(22, ceil(tw + 12)), height: 24)
    }

    override public func accessibilityPerformPress() -> Bool {
        onAction?()
        return true
    }

    override public func updateTrackingAreas() {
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

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        onAction?()
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.controlFill)
        if isHovered {
            KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.hoverOverlay)
        }
        KeelDrawing.strokeRoundedRect(rect, radius: 6, lineWidth: 1.0, color: theme.line)
        let font = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true)
        KeelTypography.drawSingleLine(countText, in: rect, font: font, color: theme.warning, alignment: .center)
    }
}

// MARK: - Chart Controls Toolbar View (`32 pt`, `chart.html` `.ch-bar`, `chart.css`)

/// `32 pt` chart toolbar hosting pinned interval favorites (`1m | 5m | 15m | 1h | 1D`), `More ⌄` (`28` intervals + `★` pins),
/// `Indicators ⌄`, `Measure ⌄`, `Patterns ⌄`, `Extended Hours`, active tool guidance + `Clear`, and replay badge (`PLAN.md` A03).
@MainActor
public final class ChartToolbarView: KeelFlippedView, KeelThemeable {
    public static let barHeight: CGFloat = 32

    public let store: KeelStore

    /// What VoiceOver calls the strip of pinned intervals.
    public var intervalGroupLabel = "" {
        didSet {
            guard oldValue != intervalGroupLabel else { return }
            pinnedStripView.setAccessibilityLabel(intervalGroupLabel)
        }
    }

    public var displayModel: ChartToolbarDisplayModel? {
        didSet {
            syncControls()
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            pinnedStripView.theme = theme
            moreButton.theme = theme
            indicatorsButton.theme = theme
            measureButton.theme = theme
            patternsButton.theme = theme
            extendedHoursButton.theme = theme
            clearToolButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public let pinnedStripView: CompactPinnedIntervalsView
    public let moreButton: CompactToolbarPullDownButton
    public let indicatorsButton: CompactToolbarPullDownButton
    public let measureButton: CompactToolbarPullDownButton
    public let patternsButton: CompactToolbarPullDownButton
    public let extendedHoursButton: CompactToolbarToggleButton
    public let clearToolButton: KeelButton

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let loc = store.localizer
        self.pinnedStripView = CompactPinnedIntervalsView(theme: theme)
        self.moreButton = CompactToolbarPullDownButton(title: loc.string("trade.more"), theme: theme)
        self.indicatorsButton = CompactToolbarPullDownButton(title: loc.string("trade.indicators"), theme: theme)
        self.measureButton = CompactToolbarPullDownButton(title: loc.string("trade.measure"), theme: theme)
        self.patternsButton = CompactToolbarPullDownButton(title: loc.string("trade.patterns"), theme: theme)
        self.extendedHoursButton = CompactToolbarToggleButton(title: loc.string("trade.extendedHours"), theme: theme)
        self.clearToolButton = KeelButton(
            title: loc.string("trade.clear"),
            role: .standard,
            size: .mini,
            theme: theme
        )
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)

        addSubview(pinnedStripView)
        addSubview(moreButton)
        addSubview(indicatorsButton)
        addSubview(measureButton)
        addSubview(patternsButton)
        addSubview(extendedHoursButton)
        addSubview(clearToolButton)

        pinnedStripView.onSelectInterval = { [weak self] intervalId in
            self?.store.selectTradeChartInterval(intervalId)
        }
        moreButton.onPress = { [weak self] in
            self?.toggleIntervalPopover()
        }
        indicatorsButton.onPress = { [weak self] in
            self?.presentIndicatorsMenu()
        }
        measureButton.onPress = { [weak self] in
            self?.presentMeasureMenu()
        }
        patternsButton.onPress = { [weak self] in
            self?.presentPatternsMenu()
        }
        extendedHoursButton.onToggle = { [weak self] in
            guard let self else { return }
            let next = !(self.displayModel?.isExtendedHoursEnabled ?? true)
            self.store.setTradeChartExtendedHours(next)
        }
        clearToolButton.onAction = { [weak self] in
            self?.store.clearTradeChartToolDrawing(leaveTool: true)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public func moreButtonAnchorInRoot(_ rootView: NSView) -> CGRect {
        convert(moreButton.frame, to: rootView)
    }

    public func toggleIntervalPopover() {
        store.toggleTradeChartIntervalPopover(anchor: PageOverlaySupport.anchor(for: moreButton.frame, of: self))
    }

    public func presentIndicatorsMenu() {
        let loc = store.localizer
        let enabledMAs = store.settings.showMovingAverages ? store.tradeChartState.enabledMovingAverages : []
        var items: [ContextMenuItemSpec] = [
            TradeMenuSpecCodec.header(id: "ma", title: loc.string("trade.movingAveragesHeader"))
        ]
        for period in ChartIntervalCatalog.availableMovingAverages {
            items.append(
                TradeMenuSpecCodec.checkable(
                    actionId: "ch-ma:\(period)",
                    title: "MA \(period)",
                    isChecked: enabledMAs.contains(period)
                )
            )
        }
        items.append(TradeMenuSpecCodec.separator(1))
        items.append(
            TradeMenuSpecCodec.checkable(
                actionId: "ch-vol",
                title: loc.string("trade.volumeItem"),
                isChecked: store.tradeChartState.showVolume
            )
        )
        items.append(
            TradeMenuSpecCodec.checkable(
                actionId: "ch-vap",
                title: loc.string("trade.volumeProfileItem"),
                isChecked: store.settings.showVolumeProfile
            )
        )
        presentMenuBelow(button: indicatorsButton, items: items)
    }

    public func presentMeasureMenu() {
        let loc = store.localizer
        let active = displayModel?.activeTool
        let items: [ContextMenuItemSpec] = MeasureKind.allCases.map { kind in
            TradeMenuSpecCodec.checkable(
                actionId: "ch-meas:\(kind.rawValue)",
                title: kind.localizedTitle(using: loc),
                isChecked: active == .measure(kind)
            )
        }
        presentMenuBelow(button: measureButton, items: items)
    }

    public func presentPatternsMenu() {
        let loc = store.localizer
        let active = displayModel?.activeTool
        func patItem(_ kind: PatternKind) -> ContextMenuItemSpec {
            TradeMenuSpecCodec.checkable(
                actionId: "ch-pat:\(kind.rawValue)",
                title: kind.localizedTitle(using: loc),
                isChecked: active == .pattern(kind)
            )
        }
        let items: [ContextMenuItemSpec] = [
            patItem(.triangle),
            patItem(.wedge),
            patItem(.channel),
            TradeMenuSpecCodec.separator(1),
            patItem(.elliottWave3),
            patItem(.elliottWave5),
            patItem(.elliottWave8),
            TradeMenuSpecCodec.separator(2),
            patItem(.headAndShoulders),
            patItem(.doubleTop),
            patItem(.doubleBottom)
        ]
        presentMenuBelow(button: patternsButton, items: items)
    }

    private func presentMenuBelow(button: NSView, items: [ContextMenuItemSpec]) {
        let localPt = CGPoint(x: button.frame.minX, y: button.frame.maxY + 4)
        let rootPt = convert(localPt, to: PageOverlaySupport.rootView(of: self))
        store.presentContextMenu(ContextMenuOverlay(x: Double(rootPt.x), y: Double(rootPt.y), items: items))
    }

    private func syncControls() {
        let loc = store.localizer
        moreButton.toolTip = loc.string("trade.moreIntervalTip")
        indicatorsButton.title = loc.string("trade.indicators")
        measureButton.title = loc.string("trade.measure")
        patternsButton.title = loc.string("trade.patterns")
        extendedHoursButton.title = loc.string("trade.extendedHours")
        clearToolButton.title = loc.string("trade.clear")

        guard let vm = displayModel else {
            clearToolButton.isHidden = true
            return
        }

        pinnedStripView.chips = vm.pinnedChips
        moreButton.title = vm.moreButtonLabel
        moreButton.isTintedActive = vm.isMoreIntervalActive
        measureButton.isTintedActive = (vm.activeTool?.isMeasure == true)
        patternsButton.isTintedActive = (vm.activeTool?.isPattern == true)
        extendedHoursButton.isOn = vm.isExtendedHoursEnabled
        extendedHoursButton.toolTip = vm.extendedHoursTooltip
        clearToolButton.isHidden = (vm.activeTool == nil)
    }

    private var separatorX: CGFloat = 0

    /// `Replaying Thu, Dec 3`, where the buttons leave room for all of it. The replay bar below the chart says the day in any case.
    private var replayBadge: (tag: KeelTagModel, size: CGSize)? {
        guard let vm = displayModel, vm.isReplaying, let text = vm.replayBadgeText, !text.isEmpty else { return nil }
        let tag = KeelTagModel(text: text, tone: .info, isCompact: false)
        let size = KeelTagView.measuredSize(for: tag)
        let clear = clearToolButton.isHidden ? 0 : clearToolButton.intrinsicContentSize.width + 8
        return extendedHoursButton.frame.maxX + 8 + clear + size.width <= bounds.width - 10 ? (tag, size) : nil
    }

    override public func layout() {
        super.layout()
        let cy = bounds.height * 0.5
        var x: CGFloat = 10

        let pinsSize = pinnedStripView.intrinsicContentSize
        pinnedStripView.frame = CGRect(x: x, y: cy - pinsSize.height * 0.5, width: pinsSize.width, height: pinsSize.height)
        x += pinsSize.width + 6

        let moreSize = moreButton.intrinsicContentSize
        moreButton.frame = CGRect(x: x, y: cy - moreSize.height * 0.5, width: moreSize.width, height: moreSize.height)
        x += moreSize.width + 7

        separatorX = x
        x += 8

        for btn in [indicatorsButton, measureButton, patternsButton] {
            let s = btn.intrinsicContentSize
            btn.frame = CGRect(x: x, y: cy - s.height * 0.5, width: s.width, height: s.height)
            x += s.width + 6
        }

        let extSize = extendedHoursButton.intrinsicContentSize
        extendedHoursButton.frame = CGRect(x: x, y: cy - extSize.height * 0.5, width: extSize.width, height: extSize.height)

        var rightX = bounds.width - 10
        if let badge = replayBadge { rightX -= badge.size.width + 8 }
        if !clearToolButton.isHidden {
            let cs = clearToolButton.intrinsicContentSize
            rightX -= cs.width
            clearToolButton.frame = CGRect(x: rightX, y: cy - cs.height * 0.5, width: cs.width, height: cs.height)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        guard bounds.width > 40, bounds.height > 0 else { return }
        let cy = bounds.height * 0.5

        // Vertical `1 × 16` separator between `More ⌄` and `Indicators ⌄`
        let sepRect = CGRect(x: separatorX, y: cy - 8, width: 1, height: 16)
        theme.line.setFill()
        sepRect.fill()

        guard let vm = displayModel else { return }
        var rightCursor = bounds.width - 10

        if let badge = replayBadge {
            rightCursor -= badge.size.width
            let tRect = CGRect(x: rightCursor, y: cy - badge.size.height * 0.5, width: badge.size.width, height: badge.size.height)
            KeelTagView.draw(model: badge.tag, in: tRect, theme: theme)
            rightCursor -= 8
        }

        if !clearToolButton.isHidden {
            rightCursor = clearToolButton.frame.minX - 8
        }

        if let banner = vm.toolBannerText, !banner.isEmpty {
            let leftLimit = extendedHoursButton.frame.maxX + 12
            let availW = max(0, rightCursor - leftLimit)
            if availW >= 60 {
                KeelTypography.drawSingleLine(
                    banner,
                    in: CGRect(x: leftLimit, y: 0, width: availW, height: bounds.height),
                    font: KeelTypography.font(.callout, tabularDigits: false),
                    color: theme.muted,
                    alignment: .right
                )
            }
        }
    }
}

// MARK: - Compact Pinned Intervals Strip & Pull-Down Controls (`chart.css` `.ch-bar`)

@MainActor
public final class CompactPinnedIntervalsView: KeelFlippedView, KeelThemeable {
    public var chips: [ChartPinnedChipDisplayItem] = [] {
        didSet {
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onSelectInterval: ((String) -> Void)?

    private var hoveredIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    public init(theme: KeelTheme = .default) {
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func chipWidths() -> [CGFloat] {
        let font = KeelTypography.systemFont(ofSize: 11.5, weight: .semibold, tabularDigits: true)
        return chips.map { chip in
            max(28, ceil(KeelTypography.measureSingleLine(chip.shortLabel, font: font).width) + 14)
        }
    }

    private func chipRects() -> [CGRect] {
        let widths = chipWidths()
        var x: CGFloat = 2
        var out: [CGRect] = []
        for w in widths {
            out.append(CGRect(x: x, y: 2, width: w, height: 18))
            x += w
        }
        return out
    }

    override public func accessibilityChildren() -> [Any]? {
        zip(chips, chipRects()).map { chip, rect in
            KeelChoiceElement.make(label: chip.tooltip, rect: rect, in: self, isSelected: chip.isSelected) { [weak self] in
                guard chip.isAvailable else { return }
                self?.onSelectInterval?(chip.id)
            }
        }
    }

    override public var intrinsicContentSize: NSSize {
        let total = chipWidths().reduce(4, +)
        return NSSize(width: max(32, total), height: 22)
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
        let rects = chipRects()
        let hit = rects.firstIndex(where: { $0.contains(pt) })
        if hit != hoveredIndex {
            hoveredIndex = hit
            toolTip = hit.map { chips[$0].tooltip }
            needsDisplay = true
        }
    }

    override public func mouseExited(with event: NSEvent) {
        hoveredIndex = nil
        toolTip = nil
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = chipRects().firstIndex(where: { $0.contains(pt) }), chips.indices.contains(idx), chips[idx].isAvailable {
            onSelectInterval?(chips[idx].id)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        KeelDrawing.fillRoundedRect(rect, radius: 6, color: theme.sunk)
        KeelDrawing.strokeRoundedRect(rect, radius: 6, lineWidth: 1.0, color: theme.line)

        let rects = chipRects()
        let font = KeelTypography.systemFont(ofSize: 11.5, weight: .semibold, tabularDigits: true)
        for (idx, chip) in chips.enumerated() where idx < rects.count {
            let r = rects[idx]
            if chip.isSelected {
                KeelDrawing.fillRoundedRect(r, radius: 4.5, color: theme.tint)
            } else if hoveredIndex == idx, chip.isAvailable {
                KeelDrawing.fillRoundedRect(r, radius: 4.5, color: theme.hoverOverlay)
            }
            let fg = chip.isSelected ? theme.onTint : (chip.isAvailable ? theme.text : theme.faint)
            KeelTypography.drawSingleLine(chip.shortLabel, in: r, font: font, color: fg, alignment: .center)
        }
    }
}

@MainActor
public final class CompactToolbarPullDownButton: KeelFlippedView, KeelThemeable {
    public var title: String {
        didSet {
            setAccessibilityLabel(title)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isTintedActive: Bool = false {
        didSet { needsDisplay = true }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onPress: (() -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    public init(title: String, theme: KeelTheme = .default) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.popUpButton)
        setAccessibilityLabel(title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.systemFont(ofSize: 11.5, weight: .medium, tabularDigits: false)
        let tw = KeelTypography.measureSingleLine(title, font: font).width
        return NSSize(width: ceil(tw + 26), height: 22)
    }

    override public func accessibilityPerformPress() -> Bool {
        onPress?()
        return true
    }

    override public func updateTrackingAreas() {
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

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        onPress?()
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let fill = isTintedActive ? theme.tint : theme.controlFill
        KeelDrawing.fillRoundedRect(rect, radius: 5.5, color: fill)
        if isHovered {
            KeelDrawing.fillRoundedRect(rect, radius: 5.5, color: theme.hoverOverlay)
        }
        if !isTintedActive {
            KeelDrawing.strokeRoundedRect(rect, radius: 5.5, lineWidth: 1.0, color: theme.line)
        }
        let fg = isTintedActive ? theme.onTint : theme.text
        let chevColor = isTintedActive ? theme.onTint : theme.muted
        let font = KeelTypography.systemFont(ofSize: 11.5, weight: isTintedActive ? .semibold : .medium, tabularDigits: false)
        let textRect = CGRect(x: 8, y: 0, width: max(0, rect.width - 22), height: rect.height)
        KeelTypography.drawSingleLine(title, in: textRect, font: font, color: fg, alignment: .left)

        let chevRect = CGRect(x: rect.maxX - 14, y: rect.midY - 4, width: 8, height: 8)
        KeelDrawing.drawChevron(direction: .down, in: chevRect, lineWidth: 1.3, color: chevColor)
    }
}

@MainActor
public final class CompactToolbarToggleButton: KeelFlippedView, KeelThemeable {
    public var title: String {
        didSet {
            setAccessibilityLabel(title)
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    public var isOn: Bool = true {
        didSet {
            setAccessibilityValue(isOn ? 1 : 0)
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    public var onToggle: (() -> Void)?

    private var isHovered = false
    private var trackingAreaRef: NSTrackingArea?

    public init(title: String, theme: KeelTheme = .default) {
        self.title = title
        self.theme = theme
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        setAccessibilityValue(1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var intrinsicContentSize: NSSize {
        let font = KeelTypography.systemFont(ofSize: 11.5, weight: .medium, tabularDigits: false)
        let tw = KeelTypography.measureSingleLine(title, font: font).width
        return NSSize(width: ceil(tw + 16), height: 22)
    }

    override public func accessibilityPerformPress() -> Bool {
        onToggle?()
        return true
    }

    override public func updateTrackingAreas() {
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

    override public func mouseEntered(with event: NSEvent) {
        isHovered = true
        needsDisplay = true
    }

    override public func mouseExited(with event: NSEvent) {
        isHovered = false
        needsDisplay = true
    }

    override public func mouseDown(with event: NSEvent) {
        onToggle?()
    }

    override public func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        let fill = isOn ? theme.controlFill : theme.controlSubtleFill
        let border = isOn ? theme.text.withAlphaComponent(0.24) : theme.line
        KeelDrawing.fillRoundedRect(rect, radius: 5.5, color: fill)
        if isHovered {
            KeelDrawing.fillRoundedRect(rect, radius: 5.5, color: theme.hoverOverlay)
        }
        KeelDrawing.strokeRoundedRect(rect, radius: 5.5, lineWidth: 1.0, color: border)
        let fg = isOn ? theme.text : theme.muted
        let font = KeelTypography.systemFont(ofSize: 11.5, weight: isOn ? .semibold : .medium, tabularDigits: false)
        KeelTypography.drawSingleLine(title, in: rect.insetBy(dx: 6, dy: 0), font: font, color: fg, alignment: .center)
    }
}

// MARK: - 28-Interval `More` Popover With `★` Favorites (`chart.html` `.ch-ivpop`, `300 pt` Wide)

/// `300 pt` Liquid Glass interval chooser popover (`popover id: "chart.iv"`, `chart.html` `.ch-ivpop`, `chart.css`).
///
/// Displays all 28 chart intervals grouped into `Seconds`, `Minutes`, `Hours`, `Days and Longer`, and `Ranges`,
/// with an interactive `★` pin/unpin button inside every interval pill.
@MainActor
public final class ChartIntervalPopover: KeelFlippedView, KeelThemeable {
    public static let preferredWidth: CGFloat = 300

    public let store: KeelStore

    public var groups: [ChartIntervalGroupDisplayModel] {
        didSet {
            cardView.groups = groups
            needsLayout = true
            needsDisplay = true
        }
    }

    public var theme: KeelTheme {
        didSet {
            userInterfaceLayoutDirection = theme.appKitLayoutDirection
            cardView.theme = theme
            needsDisplay = true
        }
    }

    public var popoverCardFrame: CGRect { cardView.frame }

    private let cardView: ChartIntervalPopoverCardView
    private var anchorInWindow: CGRect = .zero

    public init(
        store: KeelStore,
        theme: KeelTheme = .default
    ) {
        self.store = store
        let built = ChartIntervalGroupDisplayModel.buildGroups(from: store)
        self.groups = built
        self.theme = theme
        self.cardView = ChartIntervalPopoverCardView(groups: built, theme: theme)
        super.init(frame: .zero)
        userInterfaceLayoutDirection = theme.appKitLayoutDirection
        addSubview(cardView)
        takesKeyboard()
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)

        cardView.onSelectInterval = { [weak self] intervalId in
            self?.store.selectTradeChartInterval(intervalId)
        }
        cardView.onToggleStar = { [weak self] intervalId in
            self?.store.togglePinnedChartInterval(intervalId)
        }
    }

    override public var acceptsFirstResponder: Bool { true }

    public func reloadFromStore() {
        self.groups = ChartIntervalGroupDisplayModel.buildGroups(from: store)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    public var preferredCardSize: CGSize {
        CGSize(width: Self.preferredWidth, height: cardView.measuredHeight(forWidth: Self.preferredWidth))
    }

    public func place(at anchor: CGRect, within windowBounds: CGRect) {
        frame = windowBounds
        anchorInWindow = anchor
        let placed = KeelPlacement.place(
            anchor: anchor,
            size: preferredCardSize,
            preferredSide: .bottom,
            alignment: .start,
            gap: 6,
            bounds: windowBounds.insetBy(dx: 8, dy: 8)
        )
        cardView.frame = placed.frame
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !cardView.frame.contains(pt) && !anchorInWindow.contains(pt) {
            store.closePopover()
        }
    }
}

@MainActor
private final class ChartIntervalPopoverCardView: KeelFlippedView, KeelThemeable {
    struct PlacedPill {
        let item: ChartIntervalGroupDisplayModel.Item
        let pillRect: CGRect
        let starRect: CGRect
    }

    var groups: [ChartIntervalGroupDisplayModel] {
        didSet { needsDisplay = true }
    }

    var theme: KeelTheme {
        didSet { needsDisplay = true }
    }

    var onSelectInterval: ((String) -> Void)?
    var onToggleStar: ((String) -> Void)?

    private var hoveredPillId: String?
    private var hoveredStarId: String?
    private var trackingAreaRef: NSTrackingArea?

    init(groups: [ChartIntervalGroupDisplayModel], theme: KeelTheme) {
        self.groups = groups
        self.theme = theme
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    func measuredHeight(forWidth width: CGFloat) -> CGFloat {
        computeLayout(forWidth: width).totalHeight
    }

    private func computeLayout(forWidth width: CGFloat) -> (
        headers: [(title: String, footnote: String?, rect: CGRect)],
        pills: [PlacedPill],
        totalHeight: CGFloat
    ) {
        let innerLeft: CGFloat = 10
        let innerRight = max(innerLeft + 80, width - 10)
        let labelFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)

        var y: CGFloat = 8
        var headers: [(String, String?, CGRect)] = []
        var pills: [PlacedPill] = []

        for group in groups {
            y += 4
            let hRect = CGRect(x: innerLeft, y: y, width: innerRight - innerLeft, height: 18)
            headers.append((group.title, group.footnote, hRect))
            y += 20

            var x = innerLeft
            for item in group.items {
                let textW = ceil(KeelTypography.measureSingleLine(item.shortLabel, font: labelFont).width)
                let pillW = textW + 7 + 4 + 20 + 2
                if x > innerLeft && x + pillW > innerRight {
                    x = innerLeft
                    y += 28
                }
                let pRect = CGRect(x: x, y: y, width: pillW, height: 24)
                let sRect = CGRect(x: pRect.maxX - 22, y: pRect.minY + 2, width: 20, height: 20)
                pills.append(PlacedPill(item: item, pillRect: pRect, starRect: sRect))
                x += pillW + 4
            }
            y += 28
        }
        return (headers, pills, y + 6)
    }

    override func updateTrackingAreas() {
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

    override func accessibilityChildren() -> [Any]? {
        computeLayout(forWidth: bounds.width).pills.flatMap { pill -> [PageAccessibilityElement] in
            let item = pill.item
            let choose: @MainActor () -> Void = { [weak self] in self?.onSelectInterval?(item.id) }
            let reason = item.unavailableReason.map { ", \($0)" } ?? ""
            return [
                PageAccessibilityElement.make(
                    label: item.longLabel + reason, rect: pill.pillRect, in: self, isSelected: item.isSelected,
                    onPress: item.unavailableReason == nil ? choose : nil
                ),
                PageAccessibilityElement.make(
                    label: "\(item.pinStarTooltip), \(item.longLabel)", rect: pill.starRect, in: self, isSelected: item.isPinned
                ) { [weak self] in self?.onToggleStar?(item.id) }
            ]
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let layout = computeLayout(forWidth: bounds.width)
        var nextPill: String?
        var nextStar: String?
        var tip: String?
        for p in layout.pills where p.pillRect.contains(pt) {
            nextPill = p.item.id
            if p.starRect.contains(pt) {
                nextStar = p.item.id
                tip = p.item.pinStarTooltip
            } else {
                tip = p.item.unavailableReason ?? p.item.longLabel
            }
            break
        }
        if nextPill != hoveredPillId || nextStar != hoveredStarId {
            hoveredPillId = nextPill
            hoveredStarId = nextStar
            toolTip = tip
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredPillId = nil
        hoveredStarId = nil
        toolTip = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let layout = computeLayout(forWidth: bounds.width)
        for p in layout.pills where p.pillRect.contains(pt) {
            if p.starRect.contains(pt) {
                onToggleStar?(p.item.id)
            } else if p.item.unavailableReason == nil {
                onSelectInterval?(p.item.id)
            }
            return
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let r = KeelMetrics.popoverCornerRadius
        let fill = theme.glassFill(
            for: .popover,
            isOffscreen: window == nil || OffscreenRenderer.isRenderingOffscreen || theme.reduceTransparency
        )
        KeelDrawing.fillRoundedRect(rect, radius: r, color: fill)
        KeelDrawing.strokeRoundedRect(rect, radius: r, lineWidth: 1.0, color: theme.glassBorderRing)

        let layout = computeLayout(forWidth: rect.width)
        let headFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        let noteFont = KeelTypography.font(.subheadline, emphasized: false, tabularDigits: false)
        let pillFont = KeelTypography.systemFont(ofSize: 12, weight: .medium, tabularDigits: true)

        for hdr in layout.headers {
            KeelTypography.drawSingleLine(hdr.title, in: hdr.rect, font: headFont, color: theme.glassSecondaryInk, alignment: .left)
            if let note = hdr.footnote, !note.isEmpty {
                KeelTypography.drawSingleLine(note, in: hdr.rect, font: noteFont, color: theme.glassSecondaryInk, alignment: .right)
            }
        }

        for p in layout.pills {
            let isSelected = p.item.isSelected
            let pillFill = isSelected ? theme.tint : theme.controlFill
            KeelDrawing.fillRoundedRect(p.pillRect, radius: 6, color: pillFill)
            if hoveredPillId == p.item.id && !isSelected {
                KeelDrawing.fillRoundedRect(p.pillRect, radius: 6, color: theme.hoverOverlay)
            }
            if !isSelected {
                KeelDrawing.strokeRoundedRect(p.pillRect, radius: 6, lineWidth: 0.75, color: theme.line)
            }

            let fg = isSelected ? theme.onTint : (p.item.unavailableReason == nil ? theme.glassInk : theme.faint)
            let labelRect = CGRect(x: p.pillRect.minX + 7, y: p.pillRect.minY, width: max(0, p.starRect.minX - p.pillRect.minX - 7), height: p.pillRect.height)
            KeelTypography.drawSingleLine(p.item.shortLabel, in: labelRect, font: pillFont, color: fg, alignment: .left)

            if hoveredStarId == p.item.id {
                KeelDrawing.fillRoundedRect(p.starRect, radius: 4, color: theme.hoverOverlay)
            }
            let starSymbol = p.item.isPinned ? "star.fill" : "star"
            let starColor: NSColor
            if p.item.isPinned {
                starColor = isSelected ? theme.onTint : theme.warning
            } else {
                starColor = (isSelected ? theme.onTint : theme.glassSecondaryInk).withAlphaComponent(hoveredStarId == p.item.id ? 0.95 : 0.55)
            }
            KeelDrawing.drawSymbol(
                named: starSymbol,
                in: p.starRect.insetBy(dx: 3.5, dy: 3.5),
                pointSize: 11,
                weight: .medium,
                color: starColor
            )
        }
    }
}
