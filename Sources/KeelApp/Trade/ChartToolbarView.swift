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

public struct ChartRangeChipDisplayItem: Sendable, Hashable, Identifiable {
    public let id: ChartRangeId
    public let shortLabel: String
    public let longLabel: String
    public let tooltip: String
    public let isSelected: Bool
    /// False when the range's paired interval is unavailable for the contract; tooltip says why.
    public let isAvailable: Bool
    public let unavailableReason: String?

    public init(
        id: ChartRangeId,
        shortLabel: String,
        longLabel: String,
        tooltip: String,
        isSelected: Bool,
        isAvailable: Bool = true,
        unavailableReason: String? = nil
    ) {
        self.id = id
        self.shortLabel = shortLabel
        self.longLabel = longLabel
        self.tooltip = tooltip
        self.isSelected = isSelected
        self.isAvailable = isAvailable
        self.unavailableReason = unavailableReason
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
        public let isPinnable: Bool
        public let isPinned: Bool
        public let pinStarTooltip: String
        /// Why IB has no such bars of the contract on the chart; nil when it has them.
        public let unavailableReason: String?

        public init(
            id: String,
            shortLabel: String,
            longLabel: String,
            isSelected: Bool,
            isPinnable: Bool = true,
            isPinned: Bool,
            pinStarTooltip: String,
            unavailableReason: String? = nil
        ) {
            self.id = id
            self.shortLabel = shortLabel
            self.longLabel = longLabel
            self.isSelected = isSelected
            self.isPinnable = isPinnable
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

    /// Builds `More` interval groups from ONE measured `calendarOverflowIds` result (`A157`, `CHART-BAR.md` §3).
    /// `Days and Longer` is omitted completely when all five calendar intervals stand in the bar; when present,
    /// it holds only the calendar intervals that gave way, with no pin stars.
    @MainActor
    public static func buildGroups(from store: KeelStore, calendarOverflowIds: [String] = []) -> [ChartIntervalGroupDisplayModel] {
        let loc = store.localizer
        let inst = store.tradeChartState.instance()
        let activeSpec = ChartIntervalCatalog.spec(for: inst.intervalId)
        let pinnedIds = Set(ChartIntervalCatalog.normalizedPinnedIds(store.tradeChartState.pinnedIntervals))
        let overflowSet = Set(calendarOverflowIds)
        let contract = store.chartContract(forSymbol: store.navigation.activeSymbol)

        var built: [ChartIntervalGroupDisplayModel] = []
        for g in ChartIntervalGroupId.allCases {
            let specs: [ChartIntervalSpec]
            if g == .daysAndLonger {
                guard !overflowSet.isEmpty else { continue }
                specs = ChartIntervalCatalog.all.filter { $0.group == g && overflowSet.contains($0.id) }
                guard !specs.isEmpty else { continue }
            } else {
                specs = ChartIntervalCatalog.all.filter { $0.group == g }
            }
            let items = specs.map { s in
                let pinnable = s.isPinnable
                let pinned = pinnable && pinnedIds.contains(s.id)
                let longLabel = s.localizedLongLabel(using: loc)
                return Item(
                    id: s.id,
                    shortLabel: pinnable ? s.localizedShortLabel(using: loc) : s.localizedMenuPillLabel(using: loc),
                    longLabel: longLabel,
                    isSelected: s.id == activeSpec.id,
                    isPinnable: pinnable,
                    isPinned: pinned,
                    pinStarTooltip: pinnable ? loc.format(pinned ? "trade.unpinIntervalTip" : "trade.pinIntervalTip", longLabel) : "",
                    unavailableReason: store.chartIntervalRefusal(s.barInterval, for: contract)
                )
            }
            built.append(ChartIntervalGroupDisplayModel(title: g.localizedTitle(using: loc), footnote: g.footnote(using: loc), items: items))
        }
        return built
    }
}

public struct ChartToolbarDisplayModel: Sendable, Hashable {
    public let activeRangeId: ChartRangeId?
    public let rangeChips: [ChartRangeChipDisplayItem]
    public let rangeButtonLabel: String
    public let activeIntervalId: String
    public let activeIntervalShortLabel: String
    public let activeIntervalLongLabel: String
    public let calendarChips: [ChartPinnedChipDisplayItem]
    public let pinnedChips: [ChartPinnedChipDisplayItem]
    public let moreButtonLabel: String
    public let isMoreIntervalActive: Bool
    public let activeTool: ActiveChartTool?
    public let toolBannerText: String?
    public let isExtendedHoursEnabled: Bool
    public let isExtendedHoursAvailable: Bool
    public let extendedHoursTooltip: String
    public let isReplaying: Bool
    public let replayBadgeText: String?

    public init(
        activeRangeId: ChartRangeId? = nil,
        rangeChips: [ChartRangeChipDisplayItem] = [],
        rangeButtonLabel: String = "Range",
        activeIntervalId: String,
        activeIntervalShortLabel: String,
        activeIntervalLongLabel: String = "",
        calendarChips: [ChartPinnedChipDisplayItem] = [],
        pinnedChips: [ChartPinnedChipDisplayItem],
        moreButtonLabel: String,
        isMoreIntervalActive: Bool,
        activeTool: ActiveChartTool?,
        toolBannerText: String?,
        isExtendedHoursEnabled: Bool,
        isExtendedHoursAvailable: Bool = true,
        extendedHoursTooltip: String,
        isReplaying: Bool,
        replayBadgeText: String?
    ) {
        self.activeRangeId = activeRangeId
        self.rangeChips = rangeChips
        self.rangeButtonLabel = rangeButtonLabel
        self.activeIntervalId = activeIntervalId
        self.activeIntervalShortLabel = activeIntervalShortLabel
        self.activeIntervalLongLabel = activeIntervalLongLabel
        self.calendarChips = calendarChips
        self.pinnedChips = pinnedChips
        self.moreButtonLabel = moreButtonLabel
        self.isMoreIntervalActive = isMoreIntervalActive
        self.activeTool = activeTool
        self.toolBannerText = toolBannerText
        self.isExtendedHoursEnabled = isExtendedHoursEnabled
        self.isExtendedHoursAvailable = isExtendedHoursAvailable
        self.extendedHoursTooltip = extendedHoursTooltip
        self.isReplaying = isReplaying
        self.replayBadgeText = replayBadgeText
    }

    public init(_ vm: TradeChartToolbarViewModel) {
        self.init(
            activeRangeId: vm.activeRangeId,
            rangeChips: vm.rangeChips.map {
                ChartRangeChipDisplayItem(
                    id: $0.id,
                    shortLabel: $0.shortLabel,
                    longLabel: $0.longLabel,
                    tooltip: $0.tooltip,
                    isSelected: $0.isSelected,
                    isAvailable: $0.unavailableReason == nil,
                    unavailableReason: $0.unavailableReason
                )
            },
            rangeButtonLabel: vm.rangeButtonLabel,
            activeIntervalId: vm.activeIntervalId,
            activeIntervalShortLabel: vm.activeIntervalShortLabel,
            activeIntervalLongLabel: vm.activeIntervalLongLabel,
            calendarChips: vm.calendarChips.map {
                ChartPinnedChipDisplayItem(
                    id: $0.id,
                    shortLabel: $0.shortLabel,
                    tooltip: $0.tooltip,
                    isSelected: $0.isSelected,
                    isAvailable: $0.unavailableReason == nil
                )
            },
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
            isExtendedHoursAvailable: vm.isExtendedHoursAvailable,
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

/// Single measured layout plan shared by `ChartToolbarView` and `ChartIntervalPopover` (`A157`, `CHART-BAR.md` §2).
public struct ChartBarLayoutPlan: Sendable, Equatable {
    public let isRangeCollapsed: Bool
    public let visibleCalendarIds: [String]
    public let calendarOverflowIds: [String]
    public let visiblePinnedIds: [String]
    public let isToolsCollapsed: Bool
    public let moreLabel: String
    public let isMoreActive: Bool
    public let edgeInset: CGFloat
    public let groupGap: CGFloat
    public let rangeWidth: CGFloat
    public let intervalWidth: CGFloat
    public let toolsWidth: CGFloat
    public let extendedHoursWidth: CGFloat

    public static let empty = ChartBarLayoutPlan(
        isRangeCollapsed: false,
        visibleCalendarIds: ChartIntervalCatalog.fixedBarIds,
        calendarOverflowIds: [],
        visiblePinnedIds: [],
        isToolsCollapsed: false,
        moreLabel: "More",
        isMoreActive: false,
        edgeInset: 10,
        groupGap: 16,
        rangeWidth: 0,
        intervalWidth: 0,
        toolsWidth: 0,
        extendedHoursWidth: 0
    )

    @MainActor
    public static func compute(
        availableWidth: CGFloat,
        rangeChips: [ChartRangeChipDisplayItem],
        rangeCollapsedLabel: String,
        calendarChips: [ChartPinnedChipDisplayItem],
        pinnedChips: [ChartPinnedChipDisplayItem],
        activeIntervalId: String,
        activeIntervalShortLabel: String,
        defaultMoreLabel: String,
        indicatorsTitle: String,
        measureTitle: String,
        patternsTitle: String,
        toolsTitle: String,
        extendedHoursTitle: String
    ) -> ChartBarLayoutPlan {
        let stdEdge: CGFloat = 10
        let stdGap: CGFloat = 16

        let rangeFullW = ChartRangeStripView.measuredWidth(for: rangeChips)
        let rangePullW = CompactToolbarPullDownButton.measuredWidth(for: rangeCollapsedLabel)
        let toolsFullW = ChartToolsGroupView.fullWidth(indicators: indicatorsTitle, measure: measureTitle, patterns: patternsTitle)
        let toolsPullW = ChartToolsGroupView.collapsedWidth(tools: toolsTitle)
        let extW = CompactToolbarToggleButton.measuredWidth(for: extendedHoursTitle)

        let calWidthById = Dictionary(uniqueKeysWithValues: calendarChips.map { ($0.id, CompactPinnedIntervalsView.chipWidth(for: $0.shortLabel)) })
        let pinWidthById = Dictionary(uniqueKeysWithValues: pinnedChips.map { ($0.id, CompactPinnedIntervalsView.chipWidth(for: $0.shortLabel)) })
        let allCalendarIds = calendarChips.map(\.id)
        let allPinnedIds = pinnedChips.map(\.id)

        func intervalMetrics(calIds: [String], pinIds: [String]) -> (width: CGFloat, moreLabel: String, isMoreActive: Bool) {
            let visible = Set(calIds).union(pinIds)
            let moreActive = !visible.contains(activeIntervalId)
            let label = moreActive ? activeIntervalShortLabel : defaultMoreLabel
            let chipsW = calIds.reduce(0) { $0 + (calWidthById[$1] ?? 36) }
                + pinIds.reduce(0) { $0 + (pinWidthById[$1] ?? 36) }
            return (chipsW + CompactPinnedIntervalsView.moreWidth(for: label), label, moreActive)
        }

        func fits(rangeW: CGFloat, ivW: CGFloat, toolsW: CGFloat, edge: CGFloat = stdEdge, gap: CGFloat = stdGap) -> Bool {
            edge * 2 + rangeW + gap + ivW + gap + toolsW + gap + extW <= availableWidth + 0.01
        }

        func makePlan(
            isRangeCollapsed: Bool,
            visibleCal: [String],
            visiblePins: [String],
            isToolsCollapsed: Bool,
            edge: CGFloat = stdEdge,
            gap: CGFloat = stdGap
        ) -> ChartBarLayoutPlan {
            let iv = intervalMetrics(calIds: visibleCal, pinIds: visiblePins)
            let visCalSet = Set(visibleCal)
            let overflowCal = allCalendarIds.filter { !visCalSet.contains($0) }
            return ChartBarLayoutPlan(
                isRangeCollapsed: isRangeCollapsed,
                visibleCalendarIds: visibleCal,
                calendarOverflowIds: overflowCal,
                visiblePinnedIds: visiblePins,
                isToolsCollapsed: isToolsCollapsed,
                moreLabel: iv.moreLabel,
                isMoreActive: iv.isMoreActive,
                edgeInset: edge,
                groupGap: gap,
                rangeWidth: isRangeCollapsed ? rangePullW : rangeFullW,
                intervalWidth: iv.width,
                toolsWidth: isToolsCollapsed ? toolsPullW : toolsFullW,
                extendedHoursWidth: extW
            )
        }

        // Step 0: Full bar
        let fullIv = intervalMetrics(calIds: allCalendarIds, pinIds: allPinnedIds)
        if fits(rangeW: rangeFullW, ivW: fullIv.width, toolsW: toolsFullW) {
            return makePlan(isRangeCollapsed: false, visibleCal: allCalendarIds, visiblePins: allPinnedIds, isToolsCollapsed: false)
        }

        // Step 1: Range collapses to Range ▾
        if fits(rangeW: rangePullW, ivW: fullIv.width, toolsW: toolsFullW) {
            return makePlan(isRangeCollapsed: true, visibleCal: allCalendarIds, visiblePins: allPinnedIds, isToolsCollapsed: false)
        }

        // Step 2a: Q, Y move to More (keep D, W, M)
        let cal2a = allCalendarIds.filter { $0 == "D" || $0 == "W" || $0 == "M" }
        let iv2a = intervalMetrics(calIds: cal2a, pinIds: allPinnedIds)
        if fits(rangeW: rangePullW, ivW: iv2a.width, toolsW: toolsFullW) {
            return makePlan(isRangeCollapsed: true, visibleCal: cal2a, visiblePins: allPinnedIds, isToolsCollapsed: false)
        }

        // Step 2b: W, M move to More (keep D)
        let cal2b = allCalendarIds.filter { $0 == "D" }
        let iv2b = intervalMetrics(calIds: cal2b, pinIds: allPinnedIds)
        if fits(rangeW: rangePullW, ivW: iv2b.width, toolsW: toolsFullW) {
            return makePlan(isRangeCollapsed: true, visibleCal: cal2b, visiblePins: allPinnedIds, isToolsCollapsed: false)
        }

        // Step 2c: D moves to More (none of D W M Q Y in bar)
        let iv2c = intervalMetrics(calIds: [], pinIds: allPinnedIds)
        if fits(rangeW: rangePullW, ivW: iv2c.width, toolsW: toolsFullW) {
            return makePlan(isRangeCollapsed: true, visibleCal: [], visiblePins: allPinnedIds, isToolsCollapsed: false)
        }

        // Step 3: Indicators, Measure, Patterns collapse to Tools ▾
        if fits(rangeW: rangePullW, ivW: iv2c.width, toolsW: toolsPullW) {
            return makePlan(isRangeCollapsed: true, visibleCal: [], visiblePins: allPinnedIds, isToolsCollapsed: true)
        }

        // Step 4: Drop pinned intervals from the right one by one
        var remainingPins = allPinnedIds
        while !remainingPins.isEmpty {
            remainingPins.removeLast()
            let iv4 = intervalMetrics(calIds: [], pinIds: remainingPins)
            if fits(rangeW: rangePullW, ivW: iv4.width, toolsW: toolsPullW) {
                return makePlan(isRangeCollapsed: true, visibleCal: [], visiblePins: remainingPins, isToolsCollapsed: true)
            }
        }

        // Below minimum width at 16 pt gaps (down to 340 pt): keep all four glass groups uncut and shrink the 3 gaps equally.
        let ivMin = intervalMetrics(calIds: [], pinIds: [])
        let contentW = rangePullW + ivMin.width + toolsPullW + extW
        let spare = max(0, availableWidth - contentW)
        let edge: CGFloat
        let gap: CGFloat
        if spare >= stdEdge * 2 + 6 {
            edge = min(stdEdge, floor(spare / 5))
            gap = min(stdGap, max(2, floor((spare - edge * 2) / 3)))
        } else {
            edge = max(2, min(stdEdge, floor(spare / 5)))
            gap = min(stdGap, max(2, floor(max(0, spare - edge * 2) / 3)))
        }
        return makePlan(isRangeCollapsed: true, visibleCal: [], visiblePins: [], isToolsCollapsed: true, edge: edge, gap: gap)
    }
}

/// `34 pt` Trade chart toolbar with four separate capsule glass groups (`16 pt` gaps, `10 pt` leading inset):
/// lookback ranges (`5D 1M 3M YTD 1Y 5Y Max` or `Range ▾`), calendar & pinned intervals (`D W M Q Y`, pinned s/m/h) with `More ▾`,
/// tools (`Indicators ▾`, `Measure ▾`, `Patterns ▾`, or `Tools ▾`), and `Extended Hours`, plus trailing active-tool guidance,
/// `Clear`, and replay badge in leftover space (`A157`, `CHART-BAR.md`).
@MainActor
public final class ChartToolbarView: KeelFlippedView, KeelThemeable {
    public static let barHeight: CGFloat = 34

    public let store: KeelStore

    /// What VoiceOver calls each of the four groups.
    /// Empty until the page has said it: a word that was already here would never reach the group.
    public var rangeGroupLabel = "" {
        didSet {
            guard oldValue != rangeGroupLabel else { return }
            rangeStripView.setAccessibilityLabel(rangeGroupLabel)
        }
    }

    public var intervalGroupLabel = "" {
        didSet {
            guard oldValue != intervalGroupLabel else { return }
            pinnedStripView.setAccessibilityLabel(intervalGroupLabel)
        }
    }

    public var toolsGroupLabel = "" {
        didSet {
            guard oldValue != toolsGroupLabel else { return }
            toolsGroupView.setAccessibilityLabel(toolsGroupLabel)
        }
    }

    /// Notified whenever the single measured layout plan changes so open popovers follow live resize (`A157`).
    public var onLayoutPlanChanged: ((ChartBarLayoutPlan) -> Void)?

    public private(set) var currentLayoutPlan: ChartBarLayoutPlan = .empty
    /// Counters for Part 5 performance tests: a price tick alone increments none of these.
    public private(set) var controlSyncCount = 0
    public private(set) var layoutComputeCount = 0
    public private(set) var menuBuildCount = 0

    private var lastSyncedLanguage: SupportedLanguage?
    private var lastSyncedMoreOpen: Bool?
    private var lastSyncedRangeOpen: Bool?
    private var lastSyncedOpenToolSegment: ChartToolsGroupView.Segment?

    private struct LayoutInputKey: Equatable {
        let width: CGFloat
        let height: CGFloat
        let language: SupportedLanguage
        let displayModel: ChartToolbarDisplayModel?
    }

    private var lastLayoutInput: LayoutInputKey?

    public var displayModel: ChartToolbarDisplayModel? {
        didSet {
            let langChanged = lastSyncedLanguage != store.localizer.language
            let moreOpen = store.overlays.popover?.id == TradeChartToolbarViewModel.intervalPopoverId
            let rangeOpen = store.overlays.popover?.id == TradeChartToolbarViewModel.rangePopoverId
            let moreOpenChanged = lastSyncedMoreOpen != moreOpen
            let rangeOpenChanged = lastSyncedRangeOpen != rangeOpen
            let openSeg = currentOpenToolSegment()
            let openSegChanged = lastSyncedOpenToolSegment != openSeg
            guard displayModel != oldValue || langChanged || moreOpenChanged || rangeOpenChanged || openSegChanged else { return }
            lastSyncedLanguage = store.localizer.language
            lastSyncedMoreOpen = moreOpen
            lastSyncedRangeOpen = rangeOpen
            lastSyncedOpenToolSegment = openSeg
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
            rangeStripView.theme = theme
            rangePullButton.theme = theme
            pinnedStripView.theme = theme
            toolsGroupView.theme = theme
            extendedHoursButton.theme = theme
            clearToolButton.theme = theme
            needsLayout = true
            needsDisplay = true
        }
    }

    /// Group 1: full range strip or collapsed `Range ▾` pull-down (mutually exclusive; 1 glass body at any time).
    public let rangeStripView: ChartRangeStripView
    public let rangePullButton: CompactToolbarPullDownButton
    /// Group 2: calendar + pinned intervals + `More ▾` in ONE glass body.
    public let pinnedStripView: CompactPinnedIntervalsView
    /// Group 3: `Indicators ▾ Measure ▾ Patterns ▾` or `Tools ▾` in ONE glass body.
    public let toolsGroupView: ChartToolsGroupView
    /// Group 4: `Extended Hours` in its own glass body, always visible.
    public let extendedHoursButton: CompactToolbarToggleButton
    /// Trailing clear button for active measure/pattern tools; shown only in leftover space behind Group 4.
    public let clearToolButton: KeelButton

    public init(store: KeelStore, theme: KeelTheme = .default) {
        self.store = store
        self.theme = theme
        let loc = store.localizer
        self.rangeStripView = ChartRangeStripView(theme: theme)
        self.rangePullButton = CompactToolbarPullDownButton(title: loc.string("trade.rangeLabel"), theme: theme)
        self.pinnedStripView = CompactPinnedIntervalsView(theme: theme)
        self.toolsGroupView = ChartToolsGroupView(theme: theme)
        self.extendedHoursButton = CompactToolbarToggleButton(title: loc.string("trade.bar.extendedHours"), theme: theme)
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

        // Four isolated glass groups: Group 1 (rangeStripView OR rangePullButton), Group 2 (pinnedStripView),
        // Group 3 (toolsGroupView), Group 4 (extendedHoursButton).
        rangePullButton.usesOwnGlass = true
        extendedHoursButton.usesOwnGlass = true
        rangePullButton.isHidden = true
        clearToolButton.isHidden = true

        addSubview(rangeStripView)
        addSubview(rangePullButton)
        addSubview(pinnedStripView)
        addSubview(toolsGroupView)
        addSubview(extendedHoursButton)
        addSubview(clearToolButton)

        rangeStripView.onSelectRange = { [weak self] rangeId in
            self?.store.selectTradeChartRange(rangeId)
        }
        rangePullButton.onPress = { [weak self] in
            self?.toggleRangePopover()
        }
        pinnedStripView.onSelectInterval = { [weak self] intervalId in
            self?.store.selectTradeChartInterval(intervalId)
        }
        pinnedStripView.onPressMore = { [weak self] in
            self?.toggleIntervalPopover()
        }
        toolsGroupView.onPressSegment = { [weak self] segment in
            guard let self else { return }
            switch segment {
            case .indicators: self.presentIndicatorsMenu()
            case .measure: self.presentMeasureMenu()
            case .patterns: self.presentPatternsMenu()
            case .tools: self.presentToolsMenu()
            }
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

    private func currentOpenToolSegment() -> ChartToolsGroupView.Segment? {
        guard let firstId = store.overlays.contextMenu?.items.first?.id else { return nil }
        if firstId == "ma" || firstId.hasPrefix("ch-ma:") { return .indicators }
        if firstId.hasPrefix("ch-meas:") { return .measure }
        if firstId.hasPrefix("ch-pat:") { return .patterns }
        if firstId.hasPrefix("ch-tools:") { return .tools }
        return nil
    }

    public func rangeButtonAnchorInRoot(_ rootView: NSView) -> CGRect {
        let source: NSView = rangePullButton.isHidden ? rangeStripView : rangePullButton
        return convert(source.frame, to: rootView)
    }

    public func moreButtonAnchorInRoot(_ rootView: NSView) -> CGRect {
        let moreInSelf = pinnedStripView.convert(pinnedStripView.moreSegmentRect, to: self)
        return convert(moreInSelf, to: rootView)
    }

    public func toggleRangePopover() {
        let rect = rangePullButton.isHidden ? rangeStripView.frame : rangePullButton.frame
        store.toggleTradeChartRangePopover(anchor: PageOverlaySupport.anchor(for: rect, of: self))
    }

    public func toggleIntervalPopover() {
        let moreInSelf = pinnedStripView.convert(pinnedStripView.moreSegmentRect, to: self)
        store.toggleTradeChartIntervalPopover(anchor: PageOverlaySupport.anchor(for: moreInSelf, of: self))
    }

    public func presentIndicatorsMenu() {
        let rect = toolsGroupView.convert(toolsGroupView.segmentRect(for: .indicators), to: self)
        presentMenuBelow(rect: rect, items: indicatorItems())
    }

    public func presentMeasureMenu() {
        let rect = toolsGroupView.convert(toolsGroupView.segmentRect(for: .measure), to: self)
        presentMenuBelow(rect: rect, items: measureItems())
    }

    public func presentPatternsMenu() {
        let rect = toolsGroupView.convert(toolsGroupView.segmentRect(for: .patterns), to: self)
        presentMenuBelow(rect: rect, items: patternItems())
    }

    /// Collapsed `Tools ▾` menu holding Indicators, Measure, and Patterns as submenus (`CHART-BAR.md` §2).
    public func presentToolsMenu() {
        let loc = store.localizer
        let items = [
            TradeMenuSpecCodec.submenuParent(actionId: "ch-tools:0", title: loc.string("trade.indicators"), submenu: indicatorItems()),
            TradeMenuSpecCodec.submenuParent(actionId: "ch-tools:1", title: loc.string("trade.measure"), submenu: measureItems()),
            TradeMenuSpecCodec.submenuParent(actionId: "ch-tools:2", title: loc.string("trade.patterns"), submenu: patternItems())
        ]
        let rect = toolsGroupView.convert(toolsGroupView.segmentRect(for: .tools), to: self)
        presentMenuBelow(rect: rect, items: items)
    }

    private func indicatorItems() -> [ContextMenuItemSpec] {
        menuBuildCount += 1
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
        menuBuildCount += 1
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
        menuBuildCount += 1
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

    private func presentMenuBelow(rect: CGRect, items: [ContextMenuItemSpec]) {
        let localPt = CGPoint(x: rect.minX, y: rect.maxY + 4)
        let rootPt = convert(localPt, to: PageOverlaySupport.rootView(of: self))
        store.presentContextMenu(ContextMenuOverlay(x: Double(rootPt.x), y: Double(rootPt.y), items: items))
    }

    private func syncControls() {
        controlSyncCount += 1
        let loc = store.localizer
        pinnedStripView.moreToolTip = loc.string("trade.moreIntervalTip")
        toolsGroupView.indicatorsTitle = loc.string("trade.indicators")
        toolsGroupView.measureTitle = loc.string("trade.measure")
        toolsGroupView.patternsTitle = loc.string("trade.patterns")
        toolsGroupView.toolsTitle = loc.string("trade.bar.tools")
        toolsGroupView.toolsToolTip = loc.string("trade.moreTools")
        toolsGroupView.openSegment = currentOpenToolSegment()
        extendedHoursButton.title = loc.string("trade.bar.extendedHours")
        clearToolButton.title = loc.string("trade.clear")

        guard let vm = displayModel else {
            clearToolButton.isHidden = true
            return
        }

        rangeStripView.chips = vm.rangeChips
        rangePullButton.title = vm.rangeButtonLabel
        rangePullButton.isTintedActive = (vm.activeRangeId != nil)
        rangePullButton.isShowingOpen = store.overlays.popover?.id == TradeChartToolbarViewModel.rangePopoverId
        if let activeRange = vm.activeRangeId, let chip = vm.rangeChips.first(where: { $0.id == activeRange }) {
            rangePullButton.toolTip = chip.tooltip
            rangePullButton.setAccessibilityLabel("\(chip.longLabel), \(loc.string("a11y.group.range"))")
        } else {
            rangePullButton.toolTip = loc.string("trade.rangeTip")
            rangePullButton.setAccessibilityLabel(loc.string("trade.rangeLabel"))
        }

        pinnedStripView.isMoreShowingOpen = store.overlays.popover?.id == TradeChartToolbarViewModel.intervalPopoverId
        toolsGroupView.isMeasureActive = (vm.activeTool?.isMeasure == true)
        toolsGroupView.isPatternActive = (vm.activeTool?.isPattern == true)
        extendedHoursButton.isOn = vm.isExtendedHoursEnabled
        extendedHoursButton.isEnabled = vm.isExtendedHoursAvailable
        extendedHoursButton.toolTip = vm.extendedHoursTooltip
        if vm.activeTool == nil {
            clearToolButton.isHidden = true
        }
    }

    /// Trailing edge of Group 4 (`Extended Hours`).
    public private(set) var groupsEnd: CGFloat = 0

    /// The four visible glass group frames in order: `[Range, Interval+More, Tools, Extended Hours]`.
    public var visibleGroupFrames: [CGRect] {
        let rangeFrame = rangePullButton.isHidden ? rangeStripView.frame : rangePullButton.frame
        return [rangeFrame, pinnedStripView.frame, toolsGroupView.frame, extendedHoursButton.frame]
    }

    /// `Replaying Thu, Dec 3`, where the groups leave room for all of it.
    private var replayBadge: (tag: KeelTagModel, size: CGSize)? {
        guard let vm = displayModel, vm.isReplaying, let text = vm.replayBadgeText, !text.isEmpty else { return nil }
        let tag = KeelTagModel(text: text, tone: .info, isCompact: false)
        let size = KeelTagView.measuredSize(for: tag)
        let clear = clearToolButton.isHidden ? 0 : clearToolButton.intrinsicContentSize.width + 8
        return groupsEnd + 8 + clear + size.width <= bounds.width - currentLayoutPlan.edgeInset ? (tag, size) : nil
    }

    override public func layout() {
        super.layout()
        guard bounds.width > 0, bounds.height > 0 else { return }
        let loc = store.localizer
        let inputKey = LayoutInputKey(
            width: bounds.width,
            height: bounds.height,
            language: loc.language,
            displayModel: displayModel
        )
        if inputKey == lastLayoutInput { return }
        lastLayoutInput = inputKey
        layoutComputeCount += 1

        let cy = bounds.height * 0.5
        let h = ChartButtonLook.height
        let y = cy - h * 0.5

        let plan: ChartBarLayoutPlan
        if let vm = displayModel {
            plan = ChartBarLayoutPlan.compute(
                availableWidth: bounds.width,
                rangeChips: vm.rangeChips,
                rangeCollapsedLabel: vm.rangeButtonLabel,
                calendarChips: vm.calendarChips,
                pinnedChips: vm.pinnedChips,
                activeIntervalId: vm.activeIntervalId,
                activeIntervalShortLabel: vm.activeIntervalShortLabel,
                defaultMoreLabel: loc.string("trade.more"),
                indicatorsTitle: loc.string("trade.indicators"),
                measureTitle: loc.string("trade.measure"),
                patternsTitle: loc.string("trade.patterns"),
                toolsTitle: loc.string("trade.bar.tools"),
                extendedHoursTitle: loc.string("trade.bar.extendedHours")
            )
            let visibleCalSet = Set(plan.visibleCalendarIds)
            let visiblePinSet = Set(plan.visiblePinnedIds)
            let barChips = vm.calendarChips.filter { visibleCalSet.contains($0.id) }
                + vm.pinnedChips.filter { visiblePinSet.contains($0.id) }
            pinnedStripView.apply(
                chips: barChips,
                moreTitle: plan.moreLabel,
                isMoreSelected: plan.isMoreActive,
                moreAccessibilityLabel: plan.isMoreActive
                    ? "\(vm.activeIntervalLongLabel), \(loc.string("trade.more"))"
                    : loc.string("trade.more")
            )
        } else {
            plan = .empty
        }

        let planChanged = plan != currentLayoutPlan
        currentLayoutPlan = plan

        // Group 1: Range (full strip or collapsed pull-down)
        rangeStripView.hide(plan.isRangeCollapsed)
        rangePullButton.hide(!plan.isRangeCollapsed)
        var x = plan.edgeInset
        if plan.isRangeCollapsed {
            rangePullButton.frame = CGRect(x: x, y: y, width: plan.rangeWidth, height: h)
        } else {
            rangeStripView.frame = CGRect(x: x, y: y, width: plan.rangeWidth, height: h)
        }
        x += plan.rangeWidth + plan.groupGap

        // Group 2: Interval + More (always one glass body)
        pinnedStripView.frame = CGRect(x: x, y: y, width: plan.intervalWidth, height: h)
        x += plan.intervalWidth + plan.groupGap

        // Group 3: Tools (full 3-segment strip or collapsed Tools ▾)
        toolsGroupView.isCollapsed = plan.isToolsCollapsed
        toolsGroupView.frame = CGRect(x: x, y: y, width: plan.toolsWidth, height: h)
        x += plan.toolsWidth + plan.groupGap

        // Group 4: Extended Hours (always visible)
        extendedHoursButton.frame = CGRect(x: x, y: y, width: plan.extendedHoursWidth, height: h)
        groupsEnd = extendedHoursButton.frame.maxX

        // Trailing Clear button only in leftover space behind Group 4; never pushes a group out.
        var rightX = bounds.width - plan.edgeInset
        if let vm = displayModel, vm.isReplaying, let text = vm.replayBadgeText, !text.isEmpty {
            let tag = KeelTagModel(text: text, tone: .info, isCompact: false)
            let size = KeelTagView.measuredSize(for: tag)
            if groupsEnd + 8 + size.width <= rightX {
                rightX -= size.width + 8
            }
        }
        if displayModel?.activeTool != nil {
            let cs = clearToolButton.intrinsicContentSize
            let clearX = rightX - cs.width
            if clearX >= groupsEnd + 8 {
                clearToolButton.isHidden = false
                clearToolButton.frame = CGRect(x: clearX, y: cy - cs.height * 0.5, width: cs.width, height: cs.height)
            } else {
                clearToolButton.isHidden = true
            }
        } else {
            clearToolButton.isHidden = true
        }

        if planChanged {
            onLayoutPlanChanged?(plan)
        }
    }

    override public func draw(_ dirtyRect: NSRect) {
        theme.background.setFill()
        bounds.fill()

        guard bounds.width > 40, bounds.height > 0 else { return }
        let cy = bounds.height * 0.5

        guard let vm = displayModel else { return }
        var rightCursor = bounds.width - currentLayoutPlan.edgeInset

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
            let leftLimit = groupsEnd + 12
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

// MARK: - Interval `More` Popover With `★` Favorites (`chart.html` `.ch-ivpop`, `300 pt` Wide)

/// `300 pt` Liquid Glass interval chooser popover (`popover id: "chart.iv"`, `A157`, `CHART-BAR.md` §3).
///
/// Displays Seconds, Minutes, Hours (with `★` pin buttons), and `Days and Longer` ONLY for calendar intervals
/// that gave way from the bar (no stars). Takes its overflow list from the single `ChartBarLayoutPlan`.
@MainActor
public final class ChartIntervalPopover: KeelFlippedView, KeelThemeable {
    public static let preferredWidth: CGFloat = 300

    public let store: KeelStore
    public private(set) var calendarOverflowIds: [String]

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
        calendarOverflowIds: [String] = [],
        theme: KeelTheme = .default
    ) {
        self.store = store
        self.calendarOverflowIds = calendarOverflowIds
        let built = ChartIntervalGroupDisplayModel.buildGroups(from: store, calendarOverflowIds: calendarOverflowIds)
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

    public func reloadFromStore(calendarOverflowIds: [String]? = nil) {
        if let calendarOverflowIds { self.calendarOverflowIds = calendarOverflowIds }
        self.groups = ChartIntervalGroupDisplayModel.buildGroups(from: store, calendarOverflowIds: self.calendarOverflowIds)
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
        let isPinnable: Bool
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
                let pillW = item.isPinnable ? (textW + 7 + 2 + 20 + 2) : (textW + 16)
                if x > innerLeft && x + pillW > innerRight {
                    x = innerLeft
                    y += pillHeight + 4
                }
                let pRect = CGRect(x: x, y: y, width: pillW, height: pillHeight)
                let sRect = item.isPinnable
                    ? CGRect(x: pRect.maxX - 22, y: pRect.minY + (pillHeight - 20) * 0.5, width: 20, height: 20)
                    : .zero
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
            var elems: [PageAccessibilityElement] = [
                PageAccessibilityElement.make(
                    label: item.longLabel + reason, rect: pill.pillRect, in: self, isSelected: item.isSelected,
                    onPress: item.unavailableReason == nil ? choose : nil
                )
            ]
            if item.isPinnable, !pill.starRect.isEmpty {
                elems.append(
                    PageAccessibilityElement.make(
                        label: [item.pinStarTooltip, item.longLabel].spokenList(), rect: pill.starRect, in: self, isSelected: item.isPinned
                    ) { [weak self] in self?.onToggleStar?(item.id) }
                )
            }
            return elems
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
            if p.item.isPinnable, p.starRect.contains(pt) {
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
        let isStar = pill.item.isPinnable && pill.starRect.contains(point)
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
            let localStar = p.item.isPinnable ? p.starRect.offsetBy(dx: -p.pillRect.minX, dy: -p.pillRect.minY) : .zero
            let state = PillVisualState(
                frame: p.pillRect,
                starRect: localStar,
                shortLabel: p.item.shortLabel,
                isSelected: p.item.isSelected,
                isPinnable: p.item.isPinnable,
                isPinned: p.item.isPinned,
                isAvailable: isAvailable,
                isPillHovered: hoveredPillId == id && hoveredStarId != id,
                isStarHovered: p.item.isPinnable && hoveredStarId == id,
                isPillPressed: pressed == Target(id: id, isStar: false),
                isStarPressed: p.item.isPinnable && pressed == Target(id: id, isStar: true),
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
        if state.isPinnable {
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
        } else {
            let labelRect = CGRect(x: 8, y: 0, width: max(0, rect.width - 16), height: rect.height)
            KeelTypography.drawSingleLine(state.shortLabel, in: labelRect, font: pillFont, color: fg, alignment: .center)
        }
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

// MARK: - Chart Range Popover (`popover id: "chart.range"`, `pop-range-*.png`, `A157`)

/// Liquid Glass lookback range popover shown from the collapsed `Range ▾` button (`pop-range-dark/light.png`, `A157`).
@MainActor
public final class ChartRangePopover: KeelFlippedView, KeelThemeable {
    public static let preferredWidth: CGFloat = 224

    public let store: KeelStore

    public var items: [ChartRangeChipDisplayItem] {
        didSet {
            cardView.items = items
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

    private let surface = KeelLayerSurfaceView(kind: .popover, theme: .default)
    private let cardView: ChartRangePopoverCardView
    private let itemsProvider: ((KeelStore) -> [ChartRangeChipDisplayItem])?
    private var anchorInWindow: CGRect = .zero
    private var hasOpened = false

    public init(
        store: KeelStore,
        itemsProvider: ((KeelStore) -> [ChartRangeChipDisplayItem])? = nil,
        theme: KeelTheme = .default,
        onSelectRange: ((ChartRangeId) -> Void)? = nil
    ) {
        self.store = store
        self.itemsProvider = itemsProvider
        self.theme = theme
        let built = itemsProvider?(store) ?? Self.buildItems(from: store)
        self.items = built
        self.cardView = ChartRangePopoverCardView(items: built, theme: theme)
        super.init(frame: .zero)
        addSubview(surface)
        addSubview(cardView)
        takesKeyboard()
        setAccessibilityElement(true)
        setAccessibilityRole(.popover)

        cardView.onSelectRange = { [weak self] rangeId in
            if let onSelectRange {
                onSelectRange(rangeId)
            } else {
                self?.store.selectTradeChartRange(rangeId)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    override public var acceptsFirstResponder: Bool { true }

    public static func buildItems(from store: KeelStore) -> [ChartRangeChipDisplayItem] {
        let loc = store.localizer
        let inst = store.tradeChartState.instance()
        let contract = store.chartContract(forSymbol: store.navigation.activeSymbol)
        return ChartRangeCatalog.all.map { spec in
            let refusal = store.chartRangeRefusal(spec, for: contract)
            let longLabel = spec.localizedLongLabel(using: loc)
            return ChartRangeChipDisplayItem(
                id: spec.id,
                shortLabel: spec.localizedShortLabel(using: loc),
                longLabel: longLabel,
                tooltip: refusal ?? longLabel,
                isSelected: inst.rangeId == spec.id,
                isAvailable: refusal == nil,
                unavailableReason: refusal
            )
        }
    }

    public func reloadFromStore() {
        self.items = itemsProvider?(store) ?? Self.buildItems(from: store)
    }

    public var preferredCardSize: CGSize {
        CGSize(width: Self.preferredWidth, height: cardView.measuredHeight)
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

    override public func keyDown(with event: NSEvent) {
        if cardView.handleKeyDown(event) { return }
        super.keyDown(with: event)
    }

    override public func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if !cardView.frame.contains(pt) && !anchorInWindow.contains(pt) {
            store.closePopover()
        }
    }
}

@MainActor
private final class ChartRangePopoverCardView: KeelFlippedView, KeelThemeable, KeelAccessibilityHitContainer {
    private static let rowHeight: CGFloat = 42
    private static let verticalPad: CGFloat = 6
    private static let shortFont = KeelTypography.systemFont(ofSize: 13, weight: .medium, tabularDigits: true)
    private static let selectedShortFont = KeelTypography.systemFont(ofSize: 13, weight: .semibold, tabularDigits: true)
    private static let longFont = KeelTypography.systemFont(ofSize: 11, weight: .regular, tabularDigits: false)

    var items: [ChartRangeChipDisplayItem] {
        didSet {
            guard items != oldValue else { return }
            needsDisplay = true
        }
    }

    var theme: KeelTheme {
        didSet {
            guard theme != oldValue else { return }
            needsDisplay = true
        }
    }

    var onSelectRange: ((ChartRangeId) -> Void)?

    private var hoveredIndex: Int?
    private var pressedIndex: Int?
    private var highlightedIndex: Int?
    private var trackingAreaRef: NSTrackingArea?

    var measuredHeight: CGFloat {
        Self.verticalPad * 2 + CGFloat(items.count) * Self.rowHeight
    }

    init(items: [ChartRangeChipDisplayItem], theme: KeelTheme) {
        self.items = items
        self.theme = theme
        super.init(frame: .zero)
        KeelPressEnd.watch(self) { [weak self] clearHover in
            guard let self else { return }
            let changed = self.pressedIndex != nil || (clearHover && self.hoveredIndex != nil)
            self.pressedIndex = nil
            if clearHover { self.hoveredIndex = nil; self.toolTip = nil }
            if changed { self.needsDisplay = true }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("Programmatic AppKit only")
    }

    private func rowRect(at index: Int) -> CGRect {
        CGRect(x: 6, y: Self.verticalPad + CGFloat(index) * Self.rowHeight, width: max(0, bounds.width - 12), height: Self.rowHeight)
    }

    private func rowIndex(at point: CGPoint) -> Int? {
        for idx in items.indices where rowRect(at: idx).contains(point) { return idx }
        return nil
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 126: // Up
            moveHighlight(delta: -1)
            return true
        case 125: // Down
            moveHighlight(delta: 1)
            return true
        case 36, 49: // Return, Space
            let idx = highlightedIndex ?? items.firstIndex(where: \.isSelected) ?? items.firstIndex(where: \.isAvailable)
            if let idx, items.indices.contains(idx), items[idx].isAvailable {
                onSelectRange?(items[idx].id)
            }
            return true
        default:
            return false
        }
    }

    private func moveHighlight(delta: Int) {
        let base = highlightedIndex ?? items.firstIndex(where: \.isSelected)
        var next = base.map { $0 + delta } ?? (delta > 0 ? 0 : items.count - 1)
        while items.indices.contains(next), !items[next].isAvailable { next += delta }
        if items.indices.contains(next) {
            highlightedIndex = next
            needsDisplay = true
        }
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
        var result: [PageAccessibilityElement] = []
        for (idx, item) in items.enumerated() {
            let reason = item.unavailableReason.map { ", \($0)" } ?? ""
            let choose: @MainActor () -> Void = { [weak self] in self?.onSelectRange?(item.id) }
            result.append(PageAccessibilityElement.make(
                label: "\(item.shortLabel), \(item.longLabel)\(reason)",
                rect: rowRect(at: idx),
                in: self,
                isSelected: item.isSelected,
                onPress: item.isAvailable ? choose : nil
            ))
        }
        return result
    }

    override func accessibilityHitTest(_ point: NSPoint) -> Any? {
        keelAccessibilityHitTestChild(at: point) { ($0 as? ChartRangePopoverCardView)?.keelAccessibilityChild(at: point) }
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
        let idx = rowIndex(at: convert(event.locationInWindow, from: nil))
        guard idx != hoveredIndex else { return }
        hoveredIndex = idx
        highlightedIndex = nil
        toolTip = idx.flatMap { items[$0].unavailableReason }
        needsDisplay = true
    }

    override func mouseExited(with event: NSEvent) {
        guard hoveredIndex != nil else { return }
        hoveredIndex = nil
        toolTip = nil
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        let idx = rowIndex(at: convert(event.locationInWindow, from: nil))
        if let idx, items.indices.contains(idx), items[idx].isAvailable {
            pressedIndex = idx
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let pressed = pressedIndex else { return }
        pressedIndex = nil
        let released = rowIndex(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
        if released == pressed, items.indices.contains(pressed), items[pressed].isAvailable {
            onSelectRange?(items[pressed].id)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard bounds.width > 0, bounds.height > 0 else { return }
        for (idx, item) in items.enumerated() {
            let rect = rowRect(at: idx)
            let isHot = (hoveredIndex == idx || highlightedIndex == idx)
            let isPressed = (pressedIndex == idx && hoveredIndex == idx)
            if item.isSelected {
                KeelDrawing.fillRoundedRect(rect, radius: 7, color: theme.selectedRowOverlay)
            } else if !theme.isWindowInactive, item.isAvailable {
                if isPressed {
                    KeelDrawing.fillRoundedRect(rect, radius: 7, color: theme.glassPress)
                } else if isHot {
                    KeelDrawing.fillRoundedRect(rect, radius: 7, color: theme.glassHover)
                }
            }

            let titleColor: NSColor = item.isAvailable ? theme.glassInk : theme.faint.faded(by: 0.6)
            let subColor: NSColor = item.isAvailable ? theme.muted : theme.faint.faded(by: 0.5)
            let textLeft = rect.minX + 10
            let textRight = item.isSelected ? rect.maxX - 28 : rect.maxX - 10
            let textW = max(0, textRight - textLeft)

            KeelTypography.drawSingleLine(
                item.shortLabel,
                in: CGRect(x: textLeft, y: rect.minY + 4, width: textW, height: 18),
                font: item.isSelected ? Self.selectedShortFont : Self.shortFont,
                color: titleColor,
                alignment: .left
            )
            KeelTypography.drawSingleLine(
                item.longLabel,
                in: CGRect(x: textLeft, y: rect.minY + 21, width: max(0, rect.maxX - 10 - textLeft), height: 16),
                font: Self.longFont,
                color: subColor,
                alignment: .left
            )
            if item.isSelected {
                KeelDrawing.drawSymbol(
                    named: "checkmark",
                    in: CGRect(x: rect.maxX - 24, y: rect.minY + 6, width: 14, height: 14),
                    pointSize: 11,
                    weight: .semibold,
                    color: titleColor
                )
            }
        }
    }
}
