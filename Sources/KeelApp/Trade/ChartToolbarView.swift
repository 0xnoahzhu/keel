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
    /// `Halted`, and what it means.
    public var haltedText: String?
    public var haltedTooltip: String?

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
        (haltedText, haltedTooltip) = (vm.haltedText, vm.haltedTooltip)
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
    public static let headerHeight: CGFloat = 48

    public let store: KeelStore

    private var lastSyncedLanguage: SupportedLanguage?

    public var displayModel: TradeQuoteHeaderDisplayModel? {
        didSet {
            let langChanged = lastSyncedLanguage != store.localizer.language
            guard displayModel != oldValue || langChanged else { return }
            let buttonsLayoutChanged = langChanged
                || oldValue == nil || displayModel == nil
                || oldValue?.isReadOnlyIndex != displayModel?.isReadOnlyIndex
                || oldValue?.proxyETFSymbol != displayModel?.proxyETFSymbol
                || oldValue?.activeAlertBadgeText != displayModel?.activeAlertBadgeText
                || oldValue?.activeAlertCount != displayModel?.activeAlertCount
                || oldValue?.symbol != displayModel?.symbol
                || oldValue?.isBuyEnabled != displayModel?.isBuyEnabled
                || oldValue?.isSellEnabled != displayModel?.isSellEnabled
                || oldValue?.isOptionsEnabled != displayModel?.isOptionsEnabled
                || oldValue?.isAlertEnabled != displayModel?.isAlertEnabled
            let buttonsMetaChanged = buttonsLayoutChanged
                || oldValue?.buyDisabledReason != displayModel?.buyDisabledReason
                || oldValue?.sellDisabledReason != displayModel?.sellDisabledReason
                || oldValue?.optionsDisabledReason != displayModel?.optionsDisabledReason
                || oldValue?.alertDisabledReason != displayModel?.alertDisabledReason
                || oldValue?.activeAlertBadgeTooltip != displayModel?.activeAlertBadgeTooltip
                || oldValue?.readOnlyIndexExplanation != displayModel?.readOnlyIndexExplanation
            if buttonsMetaChanged {
                lastSyncedLanguage = store.localizer.language
                syncButtonsFromViewModel()
                if buttonsLayoutChanged {
                    needsLayout = true
                }
            } else if let vm = displayModel {
                let standing = [vm.haltedText, vm.isFrozen ? vm.frozenText : nil].compactMap { $0.map { " \($0)" } }.joined()
                setAccessibilityLabel("\(vm.symbol) \(vm.name) \(vm.lastText) \(vm.changeText) \(vm.changePercentText)\(standing)")
            }
            needsDisplay = true
        }
    }

    public var isDockedPeekOpen: Bool = false {
        didSet {
            if isDockedPeekOpen != oldValue {
                syncButtonsFromViewModel()
                needsLayout = true
                superview?.needsLayout = true
                needsDisplay = true
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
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

    /// Live frame of the alert-count button in `targetView` coordinates, or `nil` while hidden.
    public func alertCountButtonAnchor(in targetView: NSView) -> CGRect? {
        guard !alertCountButton.isHidden, !isHiddenOrHasHiddenAncestor, alertCountButton.bounds.width > 0 else { return nil }
        return targetView.convert(alertCountButton.bounds, from: alertCountButton)
    }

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

        optionsButton.customToolTip = loc.string("trade.tip.options")
        showProxyButton.customToolTip = loc.string("trade.tip.proxy")

        guard let vm = displayModel else {
            buyButton.isHidden = true
            sellButton.isHidden = true
            optionsButton.isHidden = true
            showProxyButton.isHidden = true
            alertButton.isHidden = true
            alertCountButton.isHidden = true
            return
        }

        let standing = [vm.haltedText, vm.isFrozen ? vm.frozenText : nil, vm.isReadOnlyIndex ? vm.readOnlyIndexExplanation : nil]
            .compactMap { $0.map { " \($0)" } }
            .joined()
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
        alertButton.customToolTip = loc.format("trade.tip.newAlert", vm.symbol)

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

    private func buttonsWidth() -> CGFloat {
        let buttons: [NSView] = [alertCountButton, alertButton, showProxyButton, optionsButton, sellButton, buyButton]
        var total: CGFloat = 0
        var placedAny = false
        for v in buttons where !v.isHidden {
            let s = v.intrinsicContentSize
            if placedAny {
                total += (v === alertButton && !alertCountButton.isHidden) ? 3 : 6
            }
            total += s.width
            placedAny = true
        }
        return total
    }

    private struct RowDecisionContext: Equatable {
        let symbol: String
        let width: Int
        let isDockedPeekOpen: Bool
        let isReadOnlyIndex: Bool
        let buttonsWidth: Int
    }

    private var latchedSecondRow: (context: RowDecisionContext, wrapped: Bool)?

    private func minimumRow1Width() -> CGFloat {
        guard let vm = displayModel else { return 0 }
        let symFont = KeelTypography.font(.title3, emphasized: true, tabularDigits: false)
        let lastFont = KeelTypography.figures(ofSize: 30, weight: .semibold)
        let symW = KeelTypography.measureSingleLine(vm.symbol, font: symFont).width
        let lastW = KeelTypography.measureSingleLine(HeadFigures.widest(vm.lastText), font: lastFont).width
        var needed = 12 + symW + 12 + lastW + 12
        let quoteText = vm.isReadOnlyIndex || !vm.hasOrderBookQuote ? nil : vm.bidAskText
        if !isDockedPeekOpen, let quoteText {
            let arrFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)
            let changeFont = KeelTypography.figures(ofSize: 15, weight: .regular)
            let numberFont = KeelTypography.figures(ofSize: 13, weight: .regular)
            let arrowW = vm.directionArrow.isEmpty ? 0 : KeelTypography.measureSingleLine(vm.directionArrow, font: arrFont).width + 4
            let fullChange = vm.changeText == KeelFormat.emDash ? KeelFormat.emDash : "\(vm.changeText) \(vm.changePercentText)"
            let changeW = KeelTypography.measureSingleLine(HeadFigures.widest(fullChange), font: changeFont).width
            let quoteW = KeelTypography.measureSingleLine(HeadFigures.widest(quoteText), font: numberFont).width
            needed += arrowW + changeW + 12 + quoteW + 12
        }
        return needed
    }

    /// Moves the trailing action buttons onto a second row when the pane (e.g. narrow window beside docked 560 pt Peek)
    /// cannot hold the 30 pt price and buttons on one line without colliding. Latches while only figures of the same symbol
    /// tick at the same width and preview state so the header height never bounces back and forth (`A153`).
    private func buttonsOnSecondRow(forWidth width: CGFloat) -> Bool {
        let bWidth = buttonsWidth()
        guard let vm = displayModel, width > 80, bWidth > 0 else {
            latchedSecondRow = nil
            return false
        }
        let ctx = RowDecisionContext(
            symbol: vm.symbol,
            width: Int(width.rounded()),
            isDockedPeekOpen: isDockedPeekOpen,
            isReadOnlyIndex: vm.isReadOnlyIndex,
            buttonsWidth: Int(bWidth.rounded())
        )
        let needsSecondRow = minimumRow1Width() + bWidth + 12 > width
        if let latched = latchedSecondRow, latched.context == ctx {
            if latched.wrapped { return true }
            if needsSecondRow {
                latchedSecondRow = (ctx, true)
                return true
            }
            return false
        }
        latchedSecondRow = (ctx, needsSecondRow)
        return needsSecondRow
    }

    public func preferredHeight(forWidth width: CGFloat) -> CGFloat {
        buttonsOnSecondRow(forWidth: width) ? Self.headerHeight + 30 : Self.headerHeight
    }

    var trailingControlsStartX: CGFloat {
        if buttonsOnSecondRow(forWidth: bounds.width) {
            return bounds.width - 12
        }
        return bounds.width - 12 - buttonsWidth()
    }

    override public func layout() {
        super.layout()
        let wrapped = buttonsOnSecondRow(forWidth: bounds.width)
        let cy = wrapped ? Self.headerHeight + 13 : bounds.height * 0.5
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

    /// The figures that had room in the last drawing (for tests).
    private(set) var shownFigures: [String] = []
    /// The badges as they were drawn last (for tests).
    private(set) var shownBadges: [String] = []
    /// The change beside the price as it was drawn last (for tests).
    private(set) var shownChange = ""
    private(set) var drawnEnd: CGFloat = 0
    /// Where the figures stand that explain themselves, as they were drawn last.
    private var tips: [(rect: CGRect, text: String)] = []
    /// Exposed for tests verifying hover tooltips on header badges.
    var shownTips: [(rect: CGRect, text: String)] { tips }
    private var tipArea: NSTrackingArea?

    private func addTip(_ text: String?, from start: CGFloat, to end: CGFloat) {
        addTip(text, in: CGRect(x: start, y: 0, width: end - start, height: bounds.height))
    }

    private func addTip(_ text: String?, in rect: CGRect) {
        if let text, !text.isEmpty { tips.append((rect, text)) }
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
        let text = tips.last { $0.rect.contains(point) }?.text
        if toolTip != text { toolTip = text }
    }

    override public func mouseExited(with event: NSEvent) {
        toolTip = nil
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()
        tips = []
        shownFigures = []

        guard let vm = displayModel, bounds.width > 80, bounds.height > 0 else { return }
        let loc = store.localizer
        let h = buttonsOnSecondRow(forWidth: bounds.width) ? Self.headerHeight : bounds.height
        let maxContentX = max(120, trailingControlsStartX - 12)

        // The price stands at 30 pt semibold Menlo (line 34) with its 15 pt Menlo change on its baseline; name and figures are centered.
        let lastFont = KeelTypography.figures(ofSize: 30, weight: .semibold)
        let changeFont = KeelTypography.figures(ofSize: 15, weight: .regular)
        let textFont = KeelTypography.systemFont(ofSize: 13, weight: .regular, tabularDigits: false)
        let numberFont = KeelTypography.figures(ofSize: 13, weight: .regular)
        let symFont = KeelTypography.font(.title3, emphasized: true, tabularDigits: false)
        let arrFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)

        func width(_ text: String, _ font: NSFont) -> CGFloat { KeelTypography.measureSingleLine(text, font: font).width }

        var x: CGFloat = 12

        // 1. Symbol + Company Name (`max-width: 220 pt`)
        let idStart = x
        let symW = width(vm.symbol, symFont)
        x += symW
        // Bid and ask come before the end of a long name, and the figures after them go in one order (`A102`).
        let quoteText = vm.isReadOnlyIndex || !vm.hasOrderBookQuote ? nil : vm.bidAskText
        let quoteLabelRoom = width(loc.string("trade.bidAskLabel"), textFont) + 4
        // In the narrowest window the two prices stand without their label, which their help has.
        let quoteRoom = quoteText.map { width(HeadFigures.widest($0), numberFont) } ?? 0
        let priceRoom = width(HeadFigures.widest(vm.lastText), lastFont) + 8 + 16
            + width(HeadFigures.widest("\(vm.changeText) \(vm.changePercentText)"), changeFont) + 12
        let needsQuote = !isDockedPeekOpen && quoteText != nil
        let indexExplain = vm.isReadOnlyIndex ? vm.readOnlyIndexExplanation : nil
        let indexRoom: CGFloat = (isDockedPeekOpen && indexExplain != nil && !(indexExplain?.isEmpty ?? true))
            ? min(210, width(indexExplain ?? "", KeelTypography.font(.callout, tabularDigits: false))) + 12
            : 0
        // Halted and Delayed always stand, beside the docked preview too: the name gives way first, then the words of the change (A122).
        let stateBadges = [vm.haltedText, vm.isDelayed ? loc.string("trade.delayedBadge") : nil].compactMap(\.self)
        let badgeRoom = stateBadges.isEmpty ? 0 : stateBadges.reduce(6) {
            $0 + KeelTagView.measuredSize(for: KeelTagModel(text: $1, tone: .warning, isCompact: false)).width + 6
        }
        // Beside the preview in the narrowest window they have a line of their own below the symbol and the price.
        let isStacked = badgeRoom > 0 && x + 12 + width(vm.lastText, lastFont) + badgeRoom > maxContentX
        let stateRoom = isStacked ? 0 : badgeRoom
        let topH: CGFloat = isStacked ? max(34, h - 18) : h
        let baseline = ((topH + lastFont.ascender + lastFont.descender) * 0.5).rounded()
        func putCentered(_ text: String, at left: CGFloat, width: CGFloat, font: NSFont, color: NSColor) {
            let rect = CGRect(x: left, y: 0, width: width, height: topH)
            KeelTypography.drawSingleLine(text, in: rect, font: font, color: color)
        }
        func putOnBaseline(_ text: String, at left: CGFloat, width: CGFloat, font: NSFont, color: NSColor, raisedBy raise: CGFloat = 0) {
            let lineH = max(ceil(font.ascender - font.descender) + 2, KeelTypography.measureSingleLine(text, font: font).height)
            let rect = CGRect(x: left, y: (baseline - raise - font.ascender).rounded(), width: width, height: lineH)
            KeelTypography.drawSingleLine(text, in: rect, font: font, color: color)
        }

        putCentered(vm.symbol, at: idStart, width: symW, font: symFont, color: theme.text)
        // Company name gives way first (down to 0) before Range goes, whenever Bid x Ask and Range then both stand whole (`A153`).
        let rangeRoom: CGFloat = vm.dayRangeText.isEmpty
            ? 0
            : width(loc.string("trade.rangeLabel"), textFont) + 4 + width(HeadFigures.widest(vm.dayRangeText), numberFont)
        let sizesRoom: CGFloat = vm.bidAskSizesText.flatMap { $0.isEmpty ? nil : $0 }.map {
            max(width(HeadFigures.widestSizes, numberFont), width(HeadFigures.widest($0), numberFont)) + 8
        } ?? 0
        let extRoom: CGFloat = (needsQuote && !(vm.extendedCloseComparisonLine?.isEmpty ?? true))
            ? width(HeadFigures.widest(vm.extendedCloseComparisonLine ?? ""), textFont) + 12
            : 0
        let bidAskFullRoom: CGFloat = needsQuote ? (quoteLabelRoom + quoteRoom + sizesRoom) : 0
        let fullChangeText = vm.changeText == KeelFormat.emDash ? KeelFormat.emDash : "\(vm.changeText) \(vm.changePercentText)"
        let sessionRoom: CGFloat = vm.sessionTag.flatMap { $0.isEmpty ? nil : $0 }.map {
            KeelTagView.measuredSize(for: KeelTagModel(text: $0, tone: .info, isCompact: false)).width + 6
        } ?? 0
        let fixedNoNameEnd = idStart + symW + 12 + width(HeadFigures.widest(vm.lastText), lastFont) + 8
            + (vm.directionArrow.isEmpty ? 0 : width(vm.directionArrow, arrFont) + 4)
            + width(HeadFigures.widest(fullChangeText), changeFont)
            + 12 + stateRoom + sessionRoom + ((stateRoom > 0 || sessionRoom > 0) ? 6 : 0) + indexRoom
        let bidAskAndRangeNeed = fixedNoNameEnd + extRoom + bidAskFullRoom + (needsQuote && rangeRoom > 0 ? 12 : 0) + rangeRoom
        let nameBudgetForRange: CGFloat = (needsQuote && rangeRoom > 0 && bidAskAndRangeNeed <= maxContentX)
            ? (maxContentX - bidAskAndRangeNeed - 6)
            : .infinity
        let nameLimit = maxContentX - x - 18 - priceRoom - stateRoom - indexRoom
        let maxNameW = max(
            0,
            min(
                220 - symW - 6,
                nameLimit,
                needsQuote ? nameLimit - 6 - quoteLabelRoom - quoteRoom : .infinity,
                nameBudgetForRange
            )
        )
        if maxNameW >= 32, !vm.name.isEmpty, vm.name != vm.symbol { // the symbol stands in for a name that is not known yet
            let nameW = min(maxNameW, width(vm.name, textFont))
            putCentered(vm.name, at: x + 6, width: nameW, font: textFont, color: theme.muted)
            x += 6 + nameW
        }
        addTip(vm.name, from: idStart, to: x)
        x += 12

        // 2. Live Price (`30 pt` semibold Menlo, never shrunk) + Arrow (`11 pt`) & Signed Change (`15 pt` regular Menlo)
        let lastW = width(vm.lastText, lastFont)
        putOnBaseline(vm.lastText, at: x, width: lastW, font: lastFont, color: vm.isFrozen ? theme.muted : theme.text)
        addTip(vm.lastTradeTooltip, from: x, to: x + lastW)
        x += lastW + 8

        let chgColor: NSColor
        switch vm.tone {
        case .positive: chgColor = theme.rise
        case .negative: chgColor = theme.fall
        case .neutral, .warning, .critical: chgColor = theme.text
        }
        // Without a change there is one dash, at the height of the one in place of the price.
        let hasChange = vm.changeText != KeelFormat.emDash
        let arrowRoom = vm.directionArrow.isEmpty ? 0 : width(vm.directionArrow, arrFont) + 4
        // Beside the docked preview or in a narrow window where Bid x Ask needs room, the change steps down or yields so Bid x Ask stays whole.
        let changeWords = hasChange ? ["\(vm.changeText) \(vm.changePercentText)", vm.changePercentText] : [KeelFormat.emDash]
        let reservedAfterChange = (stateRoom == 0 ? 0 : stateRoom + 6) + indexRoom + (needsQuote ? quoteRoom + 12 : 0)
        let deltaStr = changeWords.first { x + arrowRoom + width($0, changeFont) <= maxContentX - reservedAfterChange }
            ?? (!needsQuote && indexRoom == 0 ? changeWords.first { x + arrowRoom + width($0, changeFont) <= maxContentX - (stateRoom == 0 ? 0 : stateRoom + 6) } : nil)
            ?? ""
        if !vm.directionArrow.isEmpty, !deltaStr.isEmpty {
            let arrW = width(vm.directionArrow, arrFont)
            putOnBaseline(vm.directionArrow, at: x, width: arrW, font: arrFont, color: chgColor, raisedBy: 1)
            x += arrW + 4
        }
        let deltaW = width(deltaStr, changeFont)
        (shownChange, drawnEnd) = (deltaStr, deltaStr.isEmpty ? x - 8 : x + deltaW)
        if !deltaStr.isEmpty {
            putOnBaseline(deltaStr, at: x, width: deltaW, font: changeFont, color: chgColor)
        }
        x += deltaStr.isEmpty ? 0 : deltaW + 12

        // 3. Status badges (`Session`, `Delayed 15–20 min`, `Frozen`)
        let fullDelayed = loc.string("trade.delayedBadge")
        let shortDelayed = loc.string("phrase.delayed")
        func badgeWidth(_ text: String) -> CGFloat {
            KeelTagView.measuredSize(for: KeelTagModel(text: text, tone: .warning, isCompact: false)).width
        }
        func drawBadge(_ text: String, tone: KeelTagTone, tip: String? = nil) {
            let tagModel = KeelTagModel(text: text, tone: tone, isCompact: false)
            let size = KeelTagView.measuredSize(for: tagModel)
            guard x + size.width <= maxContentX else { return }
            let rect = CGRect(x: x, y: isStacked ? h - size.height - 3 : (h - size.height) * 0.5 + 0.5, width: size.width, height: size.height)
            KeelTagView.draw(model: tagModel, in: rect, theme: theme)
            addTip(tip, in: isStacked ? rect : CGRect(x: rect.minX, y: 0, width: rect.width, height: h))
            shownBadges.append(text)
            x += size.width + 6
        }
        /// As much of a badge as has room, with `reserved` left for what comes after it.
        func cut(_ whole: String, before reserved: CGFloat = 0) -> String {
            var text = whole
            func fits() -> Bool {
                x + badgeWidth(text) <= maxContentX - reserved
            }
            while text.count > 3, !fits() { text = text.dropLast(text.hasSuffix("\u{2026}") ? 2 : 1).trimmingCharacters(in: .whitespaces) + "\u{2026}" }
            return text
        }

        let endOfPrice = x
        if isStacked { x = idStart }
        let badgesStart = x
        shownBadges = []
        if let halted = vm.haltedText {
            let delayedWanted = vm.isDelayed
                ? (x + badgeWidth(halted) + 6 + badgeWidth(fullDelayed) <= maxContentX ? fullDelayed : shortDelayed)
                : ""
            let reserve = vm.isDelayed ? min(badgeWidth(delayedWanted) + 6, max(0, maxContentX - x) * 0.5) : 0
            drawBadge(cut(halted, before: reserve), tone: .danger, tip: vm.haltedTooltip)
        }
        let delayedRoom = vm.isDelayed ? badgeWidth(fullDelayed) + 6 : 0
        if let ses = vm.sessionTag, !ses.isEmpty,
           x + badgeWidth(ses) + delayedRoom <= maxContentX,
           !needsQuote || x + badgeWidth(ses) + 12 + quoteLabelRoom + quoteRoom <= maxContentX {
            drawBadge(ses, tone: .info, tip: vm.sessionTooltip)
        }
        if vm.isDelayed {
            let delayedText = x + badgeWidth(fullDelayed) <= maxContentX ? fullDelayed : shortDelayed
            drawBadge(cut(delayedText), tone: .warning, tip: loc.string("tradeDetail.tip.delayed"))
        }
        if vm.isFrozen, let frozenText = vm.frozenText, !frozenText.isEmpty {
            // Why the price stands still is never left out: in a narrow window it is cut, and its help has the whole sentence.
            drawBadge(cut(frozenText), tone: .warning, tip: vm.frozenTooltip)
        }
        x += x > badgesStart ? 6 : (deltaStr.isEmpty ? 4 : 0)
        if isStacked { x = max(x, endOfPrice) }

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
                addTip(idxText, from: x, to: maxContentX)
            } else {
                // Even in the narrowest window beside the 560 pt docked preview, the help tag and VoiceOver still say it.
                addTip(idxText, from: 0, to: bounds.width)
            }
            return
        }

        guard !isDockedPeekOpen else { return }

        // What has no room is left out from the end, and what would come after it too: nothing comes and goes with a tick.
        var isFull = false
        /// One figure, `label value`, and what belongs to the value; left out where it does not fit as a whole.
        func putFigure(
            label: String? = nil,
            value: String,
            valueFont: NSFont = numberFont,
            valueColor: NSColor,
            more: String? = nil,
            widestMore: String = "",
            tip: String? = nil
        ) {
            guard !isFull else { return }
            let labelSpace: CGFloat = 4
            let moreSpace: CGFloat = 8
            let labelW = label.map { width($0, textFont) + labelSpace } ?? 0
            let valueW = width(value, valueFont), slot = width(HeadFigures.widest(value), valueFont)
            var more = more.flatMap { $0.isEmpty ? nil : $0 }
            var whole = labelW + slot + (more.map { max(width(widestMore, numberFont), width(HeadFigures.widest($0), numberFont)) + moreSpace } ?? 0)
            if more != nil, x + whole > maxContentX { (more, whole, isFull) = (nil, labelW + slot, true) }
            guard x + whole <= maxContentX else {
                isFull = true
                return
            }
            if let label { putCentered(label, at: x, width: labelW, font: textFont, color: theme.muted) }
            putCentered(value, at: x + labelW, width: valueW, font: valueFont, color: valueColor)
            if let more {
                putCentered(more, at: x + labelW + valueW + moreSpace, width: width(more, numberFont), font: numberFont, color: theme.muted)
            }
            addTip(tip, from: x, to: x + whole)
            shownFigures.append(value)
            x += whole + 12
        }

        if let extLine = vm.extendedCloseComparisonLine, !extLine.isEmpty,
           quoteText == nil || x + width(HeadFigures.widest(extLine), textFont) + 12 + quoteLabelRoom + quoteRoom <= maxContentX {
            putFigure(value: extLine, valueFont: textFont, valueColor: theme.text, tip: loc.string("trade.tip.extendedLine"))
        }
        if let quoteText {
            putFigure(
                label: x + quoteLabelRoom + quoteRoom <= maxContentX ? loc.string("trade.bidAskLabel") : nil, value: quoteText, valueColor: theme.text, more: vm.bidAskSizesText,
                widestMore: HeadFigures.widestSizes,
                tip: loc.string("trade.tip.bidAsk")
            )
        }
        putFigure(label: loc.string("trade.rangeLabel"), value: vm.dayRangeText, valueColor: theme.text)
        if let volText = vm.volumeText, !volText.isEmpty {
            putFigure(label: loc.string("trade.volLabel"), value: volText, valueColor: theme.text)
        }
        if !vm.lastTradeTimestampText.isEmpty {
            putFigure(value: vm.lastTradeTimestampText, valueFont: textFont, valueColor: theme.muted, tip: vm.lastTradeTooltip)
        }
    }
}

// MARK: - Chart Controls Toolbar View (`34 pt`, `chart.html` `.ch-bar`, `chart.css`)

/// `34 pt` chart toolbar hosting pinned interval favorites (`1m | 5m | 15m | 1h | 1D`), `More ⌄` (`28` intervals + `★` pins),
/// `Indicators ⌄`, `Measure ⌄`, `Patterns ⌄`, `Extended Hours`, active tool guidance + `Clear`, and replay badge (`PLAN.md` A03).
@MainActor
public final class ChartToolbarView: KeelFlippedView, KeelThemeable {
    public static let barHeight: CGFloat = 34

    public let store: KeelStore

    /// What VoiceOver calls the strip of pinned intervals.
    public var intervalGroupLabel = "" {
        didSet {
            guard oldValue != intervalGroupLabel else { return }
            pinnedStripView.setAccessibilityLabel(intervalGroupLabel)
        }
    }

    private var lastSyncedLanguage: SupportedLanguage?
    private var lastSyncedMoreOpen: Bool?

    public var displayModel: ChartToolbarDisplayModel? {
        didSet {
            let langChanged = lastSyncedLanguage != store.localizer.language
            let moreOpen = store.overlays.popover?.id == TradeChartToolbarViewModel.intervalPopoverId
            let moreOpenChanged = lastSyncedMoreOpen != moreOpen
            guard displayModel != oldValue || langChanged || moreOpenChanged else { return }
            lastSyncedLanguage = store.localizer.language
            lastSyncedMoreOpen = moreOpen
            syncControls()
            if displayModel != oldValue || langChanged {
                needsLayout = true
                needsDisplay = true
            }
        }
    }

    public var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            pinnedStripView.theme = theme
            toolsStripBody.theme = theme
            toolsStripBody.tint = theme.glassBar
            moreButton.theme = theme
            indicatorsButton.theme = theme
            measureButton.theme = theme
            patternsButton.theme = theme
            extendedHoursButton.theme = theme
            overflowButton.theme = theme
            clearToolButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    public let pinnedStripView: CompactPinnedIntervalsView
    let toolsStripBody: KeelGlassBody
    public let moreButton: CompactToolbarPullDownButton
    public let indicatorsButton: CompactToolbarPullDownButton
    public let measureButton: CompactToolbarPullDownButton
    public let patternsButton: CompactToolbarPullDownButton
    public let extendedHoursButton: CompactToolbarToggleButton
    public let clearToolButton: KeelButton
    /// What has no room in the row, beside the docked preview for one, stands in its menu (`PRF-trade-10`, A122).
    public let overflowButton: CompactToolbarPullDownButton

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let loc = store.localizer
        self.pinnedStripView = CompactPinnedIntervalsView(theme: theme)
        self.toolsStripBody = KeelGlassBody(cornerRadius: nil, tint: theme.glassBar, isInteractive: false, theme: theme)
        self.moreButton = CompactToolbarPullDownButton(title: loc.string("trade.more"), theme: theme)
        self.indicatorsButton = CompactToolbarPullDownButton(title: loc.string("trade.indicators"), theme: theme)
        self.measureButton = CompactToolbarPullDownButton(title: loc.string("trade.measure"), theme: theme)
        self.patternsButton = CompactToolbarPullDownButton(title: loc.string("trade.patterns"), theme: theme)
        self.extendedHoursButton = CompactToolbarToggleButton(title: loc.string("trade.extendedHours"), theme: theme)
        self.overflowButton = CompactToolbarPullDownButton(title: "\u{00BB}", theme: theme)
        self.clearToolButton = KeelButton(
            title: loc.string("trade.clear"),
            role: .standard,
            size: .small,
            theme: theme
        )
        super.init(frame: .zero)
        // Lifted above the readout below so that no shadow of the glass is cut off.
        wantsLayer = true
        layer?.zPosition = 1
        setAccessibilityElement(true)
        setAccessibilityRole(.toolbar)

        for tool in [moreButton, indicatorsButton, measureButton, patternsButton, extendedHoursButton, overflowButton] as [ChartBarControl] {
            tool.usesOwnGlass = false
        }
        toolsStripBody.onDraw = { [weak self] rect in self?.drawToolsStripSeparator(in: rect) }

        addSubview(pinnedStripView)
        addSubview(toolsStripBody)
        addSubview(moreButton)
        addSubview(indicatorsButton)
        addSubview(measureButton)
        addSubview(patternsButton)
        addSubview(extendedHoursButton)
        addSubview(overflowButton)
        addSubview(clearToolButton)
        overflowButton.isHidden = true
        overflowButton.onPress = { [weak self] in self?.presentOverflowMenu() }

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

    public func presentIndicatorsMenu() { presentMenuBelow(button: indicatorsButton, items: indicatorItems()) }

    public func presentMeasureMenu() { presentMenuBelow(button: measureButton, items: measureItems()) }

    public func presentPatternsMenu() { presentMenuBelow(button: patternsButton, items: patternItems()) }

    /// The menus of the buttons without room, each beside its name, so that the menu is not higher than the lowest window; and Extended Hours.
    public func presentOverflowMenu() {
        let groups = [(indicatorsButton, indicatorItems()), (measureButton, measureItems()), (patternsButton, patternItems())]
        var items = groups.filter(\.0.isHidden).enumerated().map { index, group in
            TradeMenuSpecCodec.submenuParent(actionId: "ch-more:\(index)", title: group.0.title, submenu: group.1)
        }
        if extendedHoursButton.isHidden {
            if !items.isEmpty { items.append(TradeMenuSpecCodec.separator(1)) }
            items.append(TradeMenuSpecCodec.checkable(
                actionId: "ch-ext", title: extendedHoursButton.title, isChecked: displayModel?.isExtendedHoursEnabled ?? true
            ))
        }
        presentMenuBelow(button: overflowButton, items: items)
    }

    private func indicatorItems() -> [ContextMenuItemSpec] {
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
        return items
    }

    private func measureItems() -> [ContextMenuItemSpec] {
        let loc = store.localizer
        let active = displayModel?.activeTool
        return MeasureKind.allCases.map { kind in
            TradeMenuSpecCodec.checkable(
                actionId: "ch-meas:\(kind.rawValue)",
                title: kind.localizedTitle(using: loc),
                isChecked: active == .measure(kind)
            )
        }
    }

    private func patternItems() -> [ContextMenuItemSpec] {
        let loc = store.localizer
        let active = displayModel?.activeTool
        func patItem(_ kind: PatternKind) -> ContextMenuItemSpec {
            TradeMenuSpecCodec.checkable(
                actionId: "ch-pat:\(kind.rawValue)",
                title: kind.localizedTitle(using: loc),
                isChecked: active == .pattern(kind)
            )
        }
        return [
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
        moreButton.isShowingOpen = store.overlays.popover?.id == TradeChartToolbarViewModel.intervalPopoverId
        measureButton.isTintedActive = (vm.activeTool?.isMeasure == true)
        patternsButton.isTintedActive = (vm.activeTool?.isPattern == true)
        extendedHoursButton.isOn = vm.isExtendedHoursEnabled
        extendedHoursButton.toolTip = vm.extendedHoursTooltip
        overflowButton.toolTip = loc.string("trade.moreTools")
        overflowButton.setAccessibilityLabel(loc.string("trade.moreTools"))
        clearToolButton.isHidden = (vm.activeTool == nil)
    }

    private var separatorX: CGFloat = 0
    /// Where the last button of the row ends.
    private var toolsEnd: CGFloat = 0

    /// `Replaying Thu, Dec 3`, where the buttons leave room for all of it. The replay bar below the chart says the day in any case.
    private var replayBadge: (tag: KeelTagModel, size: CGSize)? {
        guard let vm = displayModel, vm.isReplaying, let text = vm.replayBadgeText, !text.isEmpty else { return nil }
        let tag = KeelTagModel(text: text, tone: .info, isCompact: false)
        let size = KeelTagView.measuredSize(for: tag)
        let clear = clearToolButton.isHidden ? 0 : clearToolButton.intrinsicContentSize.width + 8
        return toolsEnd + 8 + clear + size.width <= bounds.width - 10 ? (tag, size) : nil
    }

    override public func layout() {
        super.layout()
        let cy = bounds.height * 0.5
        let compact = bounds.width < 420
        pinnedStripView.isCompact = compact
        let edge: CGFloat = compact ? 6 : 10
        let pinsGap: CGFloat = compact ? 4 : 6
        let sepBefore: CGFloat = compact ? 4 : 8
        let sepAfter: CGFloat = compact ? 5 : 9
        var x: CGFloat = edge

        let pinsSize = pinnedStripView.intrinsicContentSize
        pinnedStripView.frame = CGRect(x: x, y: cy - pinsSize.height * 0.5, width: pinsSize.width, height: pinsSize.height)
        x += pinsSize.width + pinsGap

        let moreSize = moreButton.intrinsicContentSize
        moreButton.frame = CGRect(x: x, y: cy - moreSize.height * 0.5, width: moreSize.width, height: moreSize.height)
        x += moreSize.width + sepBefore

        let prevSeparatorX = separatorX
        separatorX = x
        x += sepAfter

        // From the end what has no room as a whole goes into the menu of the last button.
        let tools: [NSView] = [indicatorsButton, measureButton, patternsButton, extendedHoursButton]
        let widths = tools.map(\.intrinsicContentSize.width)
        let limit = bounds.width - edge - (clearToolButton.isHidden ? 0 : clearToolButton.intrinsicContentSize.width + 6)
        func end(of count: Int) -> CGFloat { x + widths.prefix(count).reduce(0) { $0 + $1 + 6 } }
        var shown = tools.count
        if end(of: shown) - 6 > limit {
            let more = overflowButton.intrinsicContentSize.width
            while shown > 0, end(of: shown) + more > limit { shown -= 1 }
        }
        for (index, tool) in tools.enumerated() {
            let size = tool.intrinsicContentSize
            tool.hide(index >= shown)
            guard index < shown else { continue }
            tool.frame = CGRect(x: x, y: cy - size.height * 0.5, width: size.width, height: size.height)
            x += size.width + 6
        }
        overflowButton.hide(shown == tools.count)
        overflowButton.isTintedActive = [measureButton, patternsButton].contains { $0.isHidden && $0.isTintedActive }
        if !overflowButton.isHidden {
            let size = overflowButton.intrinsicContentSize
            overflowButton.frame = CGRect(x: x, y: cy - size.height * 0.5, width: size.width, height: size.height)
            x += size.width + 6
        }
        toolsEnd = x - 6
        let stripFrame = CGRect(
            x: moreButton.frame.minX,
            y: cy - ChartButtonLook.height * 0.5,
            width: max(0, toolsEnd - moreButton.frame.minX),
            height: ChartButtonLook.height
        )
        let stripChanged = toolsStripBody.frame != stripFrame
        if stripChanged {
            toolsStripBody.frame = stripFrame
        }
        if stripChanged || prevSeparatorX != separatorX {
            toolsStripBody.needsDisplay = true
        }

        var rightX = bounds.width - edge
        if let badge = replayBadge { rightX -= badge.size.width + 8 }
        if !clearToolButton.isHidden {
            let cs = clearToolButton.intrinsicContentSize
            rightX -= cs.width
            clearToolButton.frame = CGRect(x: rightX, y: cy - cs.height * 0.5, width: cs.width, height: cs.height)
        }
    }

    private func drawToolsStripSeparator(in rect: CGRect) {
        let localX = separatorX - toolsStripBody.frame.minX
        guard localX > 4, localX < rect.width - 4 else { return }
        theme.glassDivider.setFill()
        CGRect(x: localX, y: rect.midY - 6, width: 1, height: 12).fill(using: .sourceOver)
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        guard bounds.width > 40, bounds.height > 0 else { return }
        let cy = bounds.height * 0.5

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
            let leftLimit = toolsEnd + 12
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
            cardView.theme = theme
            needsDisplay = true
            needsLayout = true
        }
    }

    public var popoverCardFrame: CGRect { cardView.frame }
    var selectedIntervalLens: KeelGlassLens { cardView.selectedLens }
    var intervalPillBodies: [String: KeelGlassBody] { cardView.pillBodies }
    var cardSubviewAdditionCount: Int { cardView.subviewAdditionCount }

    private let surface = KeelLayerSurfaceView(kind: .popover, theme: .default)
    private let cardView: ChartIntervalPopoverCardView
    private var anchorInWindow: CGRect = .zero
    private var hasOpened = false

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
        addSubview(surface)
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
        surface.place(in: bounds, card: placed.frame, radius: KeelMetrics.popoverCornerRadius, theme: theme)
        if !hasOpened, window != nil {
            hasOpened = true
            KeelLayerMotion.opens(self, from: CGPoint(x: placed.frame.minX + 24, y: placed.frame.minY), theme: theme)
        }
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !cardView.frame.contains(pt) && !anchorInWindow.contains(pt) {
            store.closePopover()
        }
    }
}

@MainActor
private final class ChartIntervalPopoverCardView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    struct PlacedPill {
        let item: ChartIntervalGroupDisplayModel.Item
        let pillRect: CGRect
        let starRect: CGRect
    }

    private struct PillVisualState: Equatable {
        let frame: CGRect
        let starRect: CGRect
        let shortLabel: String
        let isSelected: Bool
        let isPinned: Bool
        let isAvailable: Bool
        let isPillHovered: Bool
        let isStarHovered: Bool
        let isPillPressed: Bool
        let isStarPressed: Bool
        let theme: KeelTheme
    }

    var groups: [ChartIntervalGroupDisplayModel] {
        didSet {
            guard groups != oldValue else { return }
            syncPillBodies()
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            selectedLens.theme = theme
            syncPillBodies()
            needsDisplay = true
        }
    }

    var onSelectInterval: ((String) -> Void)?
    var onToggleStar: ((String) -> Void)?
    private(set) var subviewAdditionCount = 0

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        subviewAdditionCount += 1
    }

    private struct Target: Equatable {
        let id: String
        let isStar: Bool
    }

    private static let labelFont = KeelTypography.systemFont(ofSize: 12, weight: .regular, tabularDigits: true)
    private static let selectedLabelFont = KeelTypography.systemFont(ofSize: 12, weight: .semibold, tabularDigits: true)
    private static let lensInset: CGFloat = KeelMetrics.chipLensInset

    private(set) var pillBodies: [String: KeelGlassBody] = [:]
    let selectedLens: KeelGlassLens
    private let selectedFaceOverlay = IntervalPopoverPaintView()
    private var selectedPillId: String?
    private var pillStates: [String: PillVisualState] = [:]
    private var hoveredPillId: String?
    private var hoveredStarId: String?
    private var pressed: Target?
    private var trackingAreaRef: NSTrackingArea?

    init(groups: [ChartIntervalGroupDisplayModel], theme: KeelTheme) {
        self.groups = groups
        self.theme = theme
        self.selectedLens = KeelGlassLens(theme: theme)
        super.init(frame: .zero)
        clipsToBounds = false
        selectedLens.isHidden = true
        selectedFaceOverlay.onDraw = { [weak self] _ in self?.drawSelectedPillFace() }
        addSubview(selectedLens)
        addSubview(selectedFaceOverlay)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let changed = self.pressed != nil || (clearHover && (self.hoveredPillId != nil || self.hoveredStarId != nil))
            self.pressed = nil
            if clearHover {
                self.hoveredPillId = nil
                self.hoveredStarId = nil
                self.toolTip = nil
            }
            if changed { self.syncPillBodies() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override func layout() {
        super.layout()
        syncPillBodies()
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
        // Reserve width for semibold so nothing shifts when another interval is chosen (`design/docs/LIQUID-GLASS-RULES.md`, section 0).
        let measureFont = Self.selectedLabelFont
        let pillHeight = KeelControlSize.small.height

        var y: CGFloat = 8
        var headers: [(String, String?, CGRect)] = []
        var pills: [PlacedPill] = []

        for group in groups {
            y += 4
            let hRect = CGRect(x: innerLeft, y: y, width: innerRight - innerLeft, height: 18)
            headers.append((group.title, group.footnote, hRect))
            y += 18

            var x = innerLeft
            for item in group.items {
                let textW = ceil(KeelTypography.measureSingleLine(item.shortLabel, font: measureFont).width)
                let pillW = textW + 7 + 2 + 20 + 2
                if x > innerLeft && x + pillW > innerRight {
                    x = innerLeft
                    y += pillHeight + 4
                }
                let pRect = CGRect(x: x, y: y, width: pillW, height: pillHeight)
                let sRect = CGRect(x: pRect.maxX - 22, y: pRect.minY + (pillHeight - 20) * 0.5, width: 20, height: 20)
                pills.append(PlacedPill(item: item, pillRect: pRect, starRect: sRect))
                x += pillW + 4
            }
            y += pillHeight + 4
        }
        return (headers, pills, y + 8)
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
                    label: [item.pinStarTooltip, item.longLabel].spokenList(), rect: pill.starRect, in: self, isSelected: item.isPinned
                ) { [weak self] in self?.onToggleStar?(item.id) }
            ]
        }
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? ChartIntervalPopoverCardView)?.keelAccessibilityChild(at: point) }
            ?? super.accessibilityHitTest(point)
    }

    func keelAccessibilityChild(at screenPoint: NSPoint) -> Any? {
        guard let kids = accessibilityChildren() else { return nil }
        for kid in kids.reversed() {
            if let el = kid as? NSAccessibilityElement, el.accessibilityFrame().contains(screenPoint) { return el }
        }
        return nil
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
            syncPillBodies()
        }
    }

    override func mouseExited(with event: NSEvent) {
        hoveredPillId = nil
        hoveredStarId = nil
        toolTip = nil
        syncPillBodies()
    }

    private func target(at event: NSEvent) -> Target? {
        let point = convert(event.locationInWindow, from: nil)
        guard let pill = computeLayout(forWidth: bounds.width).pills.first(where: { $0.pillRect.contains(point) }) else { return nil }
        let isStar = pill.starRect.contains(point)
        return isStar || pill.item.unavailableReason == nil ? Target(id: pill.item.id, isStar: isStar) : nil
    }

    override func mouseDown(with event: NSEvent) {
        pressed = target(at: event)
        syncPillBodies()
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed else { return }
        self.pressed = nil
        syncPillBodies()
        guard target(at: event) == pressed else { return }
        if pressed.isStar { onToggleStar?(pressed.id) } else { onSelectInterval?(pressed.id) }
    }

    private func syncPillBodies() {
        guard bounds.width > 0 else { return }
        let layout = computeLayout(forWidth: bounds.width)
        let wantedIds = Set(layout.pills.map(\.item.id))
        for (id, body) in pillBodies where !wantedIds.contains(id) {
            body.removeFromSuperview()
            pillBodies[id] = nil
            pillStates[id] = nil
        }

        var nextSelectedId: String?
        var nextSelectedRect: CGRect?

        for p in layout.pills {
            let id = p.item.id
            let body: KeelGlassBody
            let isNew: Bool
            if let existing = pillBodies[id] {
                body = existing
                isNew = false
            } else {
                let created = KeelGlassBody(cornerRadius: nil, isInteractive: true, theme: theme)
                created.frame = p.pillRect
                created.onDraw = { [weak self] localRect in self?.drawPill(id: id, in: localRect) }
                addSubview(created, positioned: .below, relativeTo: selectedLens)
                pillBodies[id] = created
                body = created
                isNew = true
            }

            if isNew || body.frame != p.pillRect {
                body.frame = p.pillRect
            }

            if p.item.isSelected {
                nextSelectedId = id
                nextSelectedRect = p.pillRect
            }

            let isAvailable = p.item.unavailableReason == nil
            let localStar = p.starRect.offsetBy(dx: -p.pillRect.minX, dy: -p.pillRect.minY)
            let state = PillVisualState(
                frame: p.pillRect,
                starRect: localStar,
                shortLabel: p.item.shortLabel,
                isSelected: p.item.isSelected,
                isPinned: p.item.isPinned,
                isAvailable: isAvailable,
                isPillHovered: hoveredPillId == id && hoveredStarId != id,
                isStarHovered: hoveredStarId == id,
                isPillPressed: pressed == Target(id: id, isStar: false),
                isStarPressed: pressed == Target(id: id, isStar: true),
                theme: theme
            )

            if isNew || pillStates[id] != state {
                pillStates[id] = state
                body.theme = theme
                let usable = isAvailable || state.isSelected
                body.isUsable = usable
                body.isFlat = false
                body.tintsPlainFill = false
                body.tint = nil
                body.plainFill = usable ? nil : theme.disabledGlassFill
                body.needsDisplay = true
            }
        }

        selectedPillId = nextSelectedId
        if let selRect = nextSelectedRect {
            let lensRect = selRect.insetBy(dx: Self.lensInset, dy: Self.lensInset)
            selectedLens.isHidden = false
            selectedLens.theme = theme
            selectedLens.put(KeelDropWay.Place(middle: lensRect.midX, width: lensRect.width), y: lensRect.minY, height: lensRect.height)
            selectedFaceOverlay.isHidden = false
            if selectedFaceOverlay.frame != selRect { selectedFaceOverlay.frame = selRect }
            ensureSelectedOrder()
            selectedFaceOverlay.needsDisplay = true
        } else {
            selectedLens.isHidden = true
            selectedFaceOverlay.isHidden = true
        }
    }

    private func ensureSelectedOrder() {
        let subs = subviews
        guard let lensIdx = subs.firstIndex(of: selectedLens),
              let faceIdx = subs.firstIndex(of: selectedFaceOverlay) else {
            addSubview(selectedLens, positioned: .above, relativeTo: nil)
            addSubview(selectedFaceOverlay, positioned: .above, relativeTo: selectedLens)
            return
        }
        let maxBodyIdx = pillBodies.values.compactMap { subs.firstIndex(of: $0) }.max() ?? -1
        if lensIdx < maxBodyIdx {
            addSubview(selectedLens, positioned: .above, relativeTo: nil)
            addSubview(selectedFaceOverlay, positioned: .above, relativeTo: selectedLens)
        } else if faceIdx <= lensIdx {
            addSubview(selectedFaceOverlay, positioned: .above, relativeTo: selectedLens)
        }
    }

    private func drawPill(id: String, in rect: CGRect) {
        guard rect.width > 0, rect.height > 0, let state = pillStates[id] else { return }
        if state.isSelected { return }
        drawPillContent(state: state, in: rect, isPlain: pillBodies[id]?.isPlain == true)
    }

    private func drawSelectedPillFace() {
        guard let id = selectedPillId, let state = pillStates[id] else { return }
        drawPillContent(state: state, in: selectedFaceOverlay.bounds, isPlain: pillBodies[id]?.isPlain == true)
    }

    private func drawPillContent(state: PillVisualState, in rect: CGRect, isPlain: Bool) {
        let radius = rect.height * 0.5

        if !state.theme.isWindowInactive, state.isAvailable || state.isSelected {
            if state.isPillPressed {
                let glow = isPlain ? state.theme.glassPress : state.theme.glassGlow
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: glow)
            } else if state.isPillHovered {
                KeelDrawing.fillRoundedRect(rect, radius: radius, color: state.theme.glassGlow)
            }
        }

        let pillFont = state.isSelected ? Self.selectedLabelFont : Self.labelFont
        let fg: NSColor = (state.isAvailable || state.isSelected) ? state.theme.glassInk : state.theme.faint.faded(by: 0.6)
        let labelRect = CGRect(x: 8, y: 0, width: max(0, state.starRect.minX - 8), height: rect.height)
        KeelTypography.drawSingleLine(state.shortLabel, in: labelRect, font: pillFont, color: fg, alignment: .left)

        let starRadius = state.starRect.height * 0.5
        if !state.theme.isWindowInactive, state.isStarPressed || state.isStarHovered {
            let starBg = state.isStarPressed ? state.theme.glassPress : state.theme.glassHover
            KeelDrawing.fillRoundedRect(state.starRect, radius: starRadius, color: starBg)
        }
        let starSymbol = state.isPinned ? "star.fill" : "star"
        let starColor: NSColor
        if state.isPinned {
            starColor = state.theme.warningFill
        } else {
            starColor = state.theme.glassInk.withAlphaComponent(state.isStarHovered ? 1 : 0.6)
        }
        KeelDrawing.drawSymbol(
            named: starSymbol,
            in: state.starRect.insetBy(dx: 3.5, dy: 3.5),
            pointSize: 11,
            weight: .regular,
            color: starColor
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds
        guard rect.width > 0, rect.height > 0 else { return }
        let layout = computeLayout(forWidth: rect.width)
        let headFont = KeelTypography.font(.subheadline, emphasized: true, tabularDigits: false)
        let noteFont = KeelTypography.font(.subheadline, emphasized: false, tabularDigits: false)

        for hdr in layout.headers {
            KeelTypography.drawSingleLine(hdr.title, in: hdr.rect, font: headFont, color: theme.glassLabel, alignment: .left)
            if let note = hdr.footnote, !note.isEmpty {
                KeelTypography.drawSingleLine(note, in: hdr.rect, font: noteFont, color: theme.glassLabel, alignment: .right)
            }
        }
    }
}

/// Draws text above the selected grey lens in `ChartIntervalPopoverCardView` while passing every click through.
@MainActor
private final class IntervalPopoverPaintView: NSView {
    var onDraw: ((CGRect) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { onDraw?(bounds) }
}
