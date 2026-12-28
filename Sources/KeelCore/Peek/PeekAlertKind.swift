import Foundation
import KeelDomain

// MARK: - Alert Preview Chart Indicator & Presentation Model (`A164`)

/// Technical overlay or sub-pane paired with an alert's candle chart (`A164`).
public enum PeekAlertChartIndicator: Sendable, Hashable, Codable {
    case none
    case movingAverage(period: Int, exponential: Bool)
    case bollinger(period: Int, width: Double)
    case rsi(period: Int, threshold: Double)
    case macd(fast: Int, slow: Int, signal: Int)
    case kdj(period: Int, kSmooth: Int, dSmooth: Int)

    public var hasSubPane: Bool {
        switch self {
        case .rsi, .macd, .kdj:
            return true
        case .none, .movingAverage, .bollinger:
            return false
        }
    }
}

/// Complete, framework-free presentation model for the Alert preview body inside the shared Peek shell (`A164`).
public struct PeekAlertPreviewViewModel: Sendable, Hashable, Codable {
    public let ruleId: String
    public let isAccountAlert: Bool
    public let isOptionAlert: Bool
    public let isIndexAlert: Bool

    // One line above the chart (non-account alerts)
    public let headerSymbolText: String
    public let headerLastText: String
    public let headerChangePercentText: String
    public let headerChangeTone: PeekSemanticTone
    public let headerChangeColorRole: SemanticColorRole
    public let isHeaderPriceStanding: Bool
    public let intervalId: String
    public let intervalShortLabel: String
    public let intervalTooltip: String

    // Account figure hero (account alerts only: no stock invented, no chart)
    public let accountLabel: String?
    public let accountValueText: String?
    public let accountValueTone: PeekSemanticTone
    public let accountValueColorRole: SemanticColorRole
    public let accountSubline: String?

    // Chart descriptors (non-account alerts)
    public let chartUnderlyingSymbol: String?
    public let chartAlertLevel: Double?
    public let chartRangeLow: Double?
    public let chartRangeHigh: Double?
    public let chartIndicator: PeekAlertChartIndicator
    public let chartDecimals: Int

    // Facts (`Bid × Ask`, `Sizes`, `Day range`, `Volume` — omitted for account; no `Bid × Ask`/`Sizes` for index)
    public let marketFacts: [PeekFactRowViewModel]

    // Group "Alert"
    public let alertGroupTitle: String
    public let alertFacts: [PeekFactRowViewModel]
    public let provenanceLine: String
    /// `As of …` when the price on the chart is an old one (`A211`).
    public var asOfText: String?
}

// MARK: - Kind 12 (`A164`): Alert Preview Builder

internal enum PeekAlertKind {
    /// The candle length on which `rule` is measured, or `nil` for alert kinds without a candle length of their own (`A164`).
    static func naturalChartIntervalId(for rule: AlertRule) -> String? {
        switch rule.condition.kind {
        case .movingAverage, .exponentialMovingAverage:
            return "D"
        case .rsi, .macd, .bollinger, .kdj:
            switch rule.condition.indicatorBarInterval {
            case .minute1: return "1m"
            case .minute5: return "5m"
            case .minute15: return "15m"
            case .day1: return "D"
            default: return "1h"
            }
        case .usualFiveMinVolume:
            return "5m"
        case .fastRise, .fastFall:
            let mins = rule.condition.parameters.int(for: .windowMinutes, default: 5) ?? 5
            return mins == 3 ? "3m" : "5m"
        case .risesAbove, .fallsBelow, .bidRisesAbove, .askFallsBelow, .entersRange,
             .upMoreThanPct, .downMoreThanPct, .breaksTodayHigh, .breaksTodayLow, .crossesPreviousClose,
             .pullbackFromHigh, .bounceFromLow,
             .volumeAbove, .turnoverAbove, .bidSizeAbove, .askSizeAbove,
             .backToMyCost, .positionPnLAbove, .positionPnLBelow, .nearMyStop, .losesMoreThanToday,
             .stockNearStrike, .stockCrossesBreakeven, .deltaBeyond, .impliedVolAbove, .impliedVolBelow,
             .daysBeforeExpiry, .optionPriceAbove, .optionPriceBelow,
             .accountDayPnLAbove, .accountDayPnLBelow, .marginCushionBelow,
             .haltedOrResumed, .newHeadline, .reminderAtTime:
            return nil
        }
    }

    static func buildAlert(
        rule: AlertRule,
        context: PeekBuildContext,
        alertStatus: String,
        alertRemark: String?,
        alertContext: AlertSubjectContext,
        chartIntervalId: String,
        fastMoveChangePercent: Double? = nil,
        priceOfNow: PriceOfNow = .awaited,
        asOfText: String? = nil
    ) -> PeekKindPayload {
        let loc = context.localizer
        let engine = EngineText(localizer: loc, now: context.clock.timestamp)
        let texts = AlertTexts(engine: engine)
        let catalog = AlertKindCatalog.shared
        let spec = ChartIntervalCatalog.spec(for: chartIntervalId)

        let sentence = engine.alertSentence(rule).withSignsKept
        let kindLabel = loc.string("peek.kind.alert")
        let isAccount = rule.subject.category == .account
        let isOption = rule.subject.category == .option
        let underlyingSymbol = rule.subject.underlyingSymbol.map(PeekBuildContext.normalized)
        let underlyingInst = underlyingSymbol.flatMap { context.instrument($0) }
        let isIndex = !isAccount && !isOption && (underlyingInst?.kind == .index || rule.subject.contract?.kind == .index)

        // Quotes: option uses its own quote for header & facts; underlying quote drives the chart and underlying levels.
        let underlyingQuote: Quote? = underlyingSymbol.map { context.quote(forSymbol: $0).withoutUnusablePrice }
        let optionContract: Contract? = if case .option(let contract, _) = rule.subject { contract } else { nil }
        let optionQuote: Quote? = optionContract.flatMap { context.market.optionQuote($0).value } ?? alertContext.optionQuote

        let displayQuote: Quote? = isOption ? optionQuote : underlyingQuote
        let displayDecimals: Int = {
            if isOption {
                return KeelFormat.priceDecimals(displayQuote?.last ?? displayQuote?.midpoint, isOption: true)
            }
            return PeekStageBuilder.priceDecimals(forPrice: underlyingQuote?.last ?? underlyingQuote?.previousClose)
        }()
        let chartDecimals = PeekStageBuilder.priceDecimals(forPrice: underlyingQuote?.last ?? underlyingQuote?.previousClose)

        // 1. Header line (symbol/contract name, last price, change %, interval button) or Account figure hero
        let headerSymbolText: String
        let headerLastText: String
        let headerChangePercentText: String
        let headerChangeTone: PeekSemanticTone
        let headerChangeColorRole: SemanticColorRole
        let isHeaderPriceStanding: Bool

        let accountLabel: String?
        let accountValueText: String?
        let accountValueTone: PeekSemanticTone
        let accountValueColorRole: SemanticColorRole
        let accountSubline: String?

        if isAccount {
            headerSymbolText = ""
            headerLastText = ""
            headerChangePercentText = ""
            headerChangeTone = .plain
            headerChangeColorRole = .neutral
            isHeaderPriceStanding = false

            let acct = alertContext.account ?? context.account
            switch rule.condition.kind {
            case .marginCushionBelow:
                accountLabel = loc.string("peek.alert.marginCushion")
                if acct.missing.contains(.excessLiquidity) || acct.netLiquidation <= 0 {
                    accountValueText = KeelFormat.emDash
                    accountValueTone = .plain
                    accountValueColorRole = .neutral
                } else {
                    let cushion = acct.computedCushionPercent
                    accountValueText = KeelFormat.decimal(cushion, decimals: 1) + "%"
                    accountValueTone = cushion < 10 ? .down : (cushion < 25 ? .warn : .plain)
                    accountValueColorRole = accountValueTone.colorRole(riseAndFall: context.riseAndFall)
                }
                accountSubline = loc.slotted("peek.alert.accountCushionSummary", [
                    "e": acct.missing.contains(.excessLiquidity) ? KeelFormat.emDash : KeelFormat.decimal(acct.excessLiquidity, decimals: 2),
                    "v": KeelFormat.decimal(acct.netLiquidation, decimals: 2)
                ])
            default:
                accountLabel = loc.string("account.dayPnL")
                if acct.missing.contains(.dayPnL) {
                    accountValueText = KeelFormat.emDash
                    accountValueTone = .plain
                    accountValueColorRole = .neutral
                } else {
                    accountValueText = KeelFormat.signed(acct.dayPnL, decimals: 2)
                    accountValueTone = PeekSemanticTone.directional(acct.dayPnL)
                    accountValueColorRole = accountValueTone.colorRole(riseAndFall: context.riseAndFall)
                }
                accountSubline = loc.slotted("peek.alert.accountSummary", [
                    "v": KeelFormat.decimal(acct.netLiquidation, decimals: 2)
                ])
            }
        } else {
            accountLabel = nil
            accountValueText = nil
            accountValueTone = .plain
            accountValueColorRole = .neutral
            accountSubline = nil

            if let optionContract {
                headerSymbolText = engine.contractLabel(optionContract)
            } else {
                headerSymbolText = underlyingSymbol ?? rule.subject.title
            }

            let shownPrice: Double? = isOption
                ? (displayQuote?.last ?? displayQuote?.midpoint ?? displayQuote?.markPrice ?? displayQuote?.previousClose)
                : (displayQuote?.closeWithoutTrade ?? displayQuote?.last ?? displayQuote?.previousClose)
            headerLastText = shownPrice.map { KeelFormat.price($0, upTo: displayDecimals) } ?? KeelFormat.emDash

            let chgPct: Double? = {
                if let pct = displayQuote?.changePercent, pct.isFinite {
                    return pct
                }
                if isOption, let px = shownPrice, let prev = displayQuote?.previousClose, prev > 0 {
                    return ((px / prev) - 1.0) * 100.0
                }
                return nil
            }()
            if !isOption, let closeText = loc.closeInPlaceOfChange(displayQuote) {
                headerChangePercentText = closeText
                headerChangeTone = .muted
                headerChangeColorRole = .neutral
            } else if let chgPct, chgPct.isFinite {
                headerChangePercentText = KeelFormat.percent(chgPct, decimals: 2, signed: true)
                let inverse = underlyingSymbol.map(Contract.risesWithFear) ?? false
                headerChangeTone = PeekSemanticTone.directional(chgPct, inverse: inverse)
                headerChangeColorRole = headerChangeTone.colorRole(riseAndFall: context.riseAndFall)
            } else {
                headerChangePercentText = ""
                headerChangeTone = .plain
                headerChangeColorRole = .neutral
            }
            isHeaderPriceStanding = context.isDisconnected
                || (displayQuote?.feedKind.isFrozen == true)
                || (displayQuote?.standstill != nil)
        }

        // 2. Chart line / range / indicator specification (exhaustive over all 44 AlertKindId cases)
        let chartSpec = chartSpecification(for: rule, alertContext: alertContext, catalog: catalog)

        // 3. Facts section (`Bid × Ask`, `Sizes`, `Day range`, `Volume`)
        let marketFacts = buildMarketFacts(
            isAccount: isAccount,
            isOption: isOption,
            isIndex: isIndex,
            quote: displayQuote,
            instrument: isOption ? nil : underlyingInst,
            decimals: displayDecimals,
            context: context
        )

        // 4. Group "Alert" facts (exhaustive over all 44 AlertKindId cases) and provenance line
        let resolvedState = resolvedStateDisplay(
            rule: rule,
            rawStatus: alertStatus,
            remark: alertRemark,
            engine: engine,
            loc: loc
        )
        let alertFacts = buildAlertFacts(
            rule: rule,
            alertStatus: alertStatus,
            resolvedState: resolvedState,
            alertContext: alertContext,
            fastMoveChangePercent: fastMoveChangePercent,
            underlyingQuote: underlyingQuote,
            // The close of yesterday is no price of now: nothing is so far away from it (`A211`).
            underlyingPrice: priceOfNow.value ?? (priceOfNow.isMissing ? nil : underlyingQuote?.last ?? underlyingQuote?.previousClose),
            runningPrice: priceOfNow.value,
            optionQuote: optionQuote,
            underlyingDecimals: chartDecimals,
            optionDecimals: displayDecimals,
            catalog: catalog,
            engine: engine,
            texts: texts,
            context: context
        )
        let provenanceLine: String = rule.isEnabled
            ? loc.string("phrase.watchesWhileOpen")
            : (resolvedState.help ?? "")

        // 5. Command bar buttons (`Edit…`, `Pause`/`Resume`, `Delete`, `Show Symbol`) — no key caps taken from the shell
        var buttons: [PeekCommandButtonViewModel] = [
            PeekCommandButtonViewModel(
                id: "cmd-alert-edit",
                title: loc.string("notifications.alerts.edit"),
                keyCap: nil,
                tooltip: loc.string("peek.alert.editTip"),
                tooltipAlignment: .leading,
                action: .editAlert(alertId: rule.id)
            ),
            PeekCommandButtonViewModel(
                id: "cmd-alert-toggle",
                title: loc.string(rule.isEnabled ? "peek.alert.pause" : "peek.alert.resume"),
                keyCap: nil,
                tooltip: loc.string(rule.isEnabled ? "notifications.alerts.pause.tip" : "notifications.alerts.resume.tip"),
                tooltipAlignment: .center,
                action: .toggleAlertEnabled(alertId: rule.id, isEnabled: !rule.isEnabled)
            ),
            PeekCommandButtonViewModel(
                id: "cmd-alert-delete",
                title: loc.string("peek.alert.delete"),
                keyCap: nil,
                tooltip: loc.string("peek.alert.deleteTip"),
                tooltipAlignment: .center,
                action: .deleteAlert(alertId: rule.id)
            )
        ]
        if let sym = underlyingSymbol, !isAccount {
            buttons.append(
                PeekCommandButtonViewModel(
                    id: "cmd-alert-symbol",
                    title: loc.string("peek.alert.showSymbol"),
                    keyCap: nil,
                    tooltip: loc.format("peek.alert.showSymbolTip", sym),
                    tooltipAlignment: .trailing,
                    action: .showSymbolInPeek(symbol: sym)
                )
            )
        }
        let cmdBar = PeekCommandBarViewModel(
            buttons: buttons,
            hasMoreButton: false,
            isMoreMenuOpen: false,
            moreTooltip: "",
            moreItems: []
        )

        // 6. Open / Return action: chart of the symbol, or Portfolio for an account alert
        let openAction: PeekCommandAction
        let openTooltip: String
        if let sym = underlyingSymbol, !isAccount {
            openAction = .openSymbolOnTrade(symbol: sym)
            openTooltip = loc.format("portfolio.menu.openSymbolOnTrade", sym)
        } else {
            openAction = .openPortfolio
            openTooltip = loc.string("peek.alert.openPortfolioTip")
        }

        var alertPreview = PeekAlertPreviewViewModel(
            ruleId: rule.id,
            isAccountAlert: isAccount,
            isOptionAlert: isOption,
            isIndexAlert: isIndex,
            headerSymbolText: headerSymbolText,
            headerLastText: headerLastText,
            headerChangePercentText: headerChangePercentText,
            headerChangeTone: headerChangeTone,
            headerChangeColorRole: headerChangeColorRole,
            isHeaderPriceStanding: isHeaderPriceStanding,
            intervalId: spec.id,
            intervalShortLabel: spec.legacyShortLabel(using: loc),
            intervalTooltip: loc.format("peek.alert.intervalTip", spec.localizedLongLabel(using: loc)),
            accountLabel: accountLabel,
            accountValueText: accountValueText,
            accountValueTone: accountValueTone,
            accountValueColorRole: accountValueColorRole,
            accountSubline: accountSubline,
            chartUnderlyingSymbol: isAccount ? nil : underlyingSymbol,
            chartAlertLevel: chartSpec.level,
            chartRangeLow: chartSpec.rangeLow,
            chartRangeHigh: chartSpec.rangeHigh,
            chartIndicator: chartSpec.indicator,
            chartDecimals: chartDecimals,
            marketFacts: marketFacts,
            alertGroupTitle: kindLabel,
            alertFacts: alertFacts,
            provenanceLine: provenanceLine
        )
        alertPreview.asOfText = asOfText

        let bodyHeight = PeekPanelMetrics.referenceHeightWithFoot
            - PeekPanelMetrics.titleBarHeight
            - PeekPanelMetrics.commandBarHeight

        let titleBar = PeekTitleBarViewModel(
            glyphName: "bell",
            glyphTone: .warn,
            title: sentence,
            kindLabel: kindLabel,
            hasOpenButton: true,
            openTooltip: openTooltip,
            dragTooltip: loc.string(context.isDocked ? "peek.bar.dragDocked" : "peek.bar.dragFloating")
        )

        let emptyHead = PeekHeadViewModel(
            eyebrowBold: "",
            eyebrowMuted: "",
            answerValue: "",
            answerTone: .plain,
            answerColorRole: .neutral,
            answerWord: "",
            answerWordTone: .plain,
            answerWordColorRole: .neutral,
            pillText: nil,
            pillTone: .plain,
            pillColorRole: .neutral,
            sentence: "",
            rightColumnMode: .none,
            quoteColumn: nil,
            answerPixelBudget: PeekPanelMetrics.answerWidthBudgetFullWidth,
            estimatedAnswerPixelWidth: 0
        )

        let tabRow = PeekTabRowViewModel(
            isVisible: false,
            hasMultipleTabs: false,
            activeTab: .overview,
            tabs: [],
            rightControlKind: .none,
            rightControlAccessibilityLabel: "",
            isRightControlHiddenKeepingPlace: false,
            rightSegments: []
        )

        var groupRows = alertFacts
        if !provenanceLine.isEmpty {
            var provenanceRow = PeekFactRowViewModel(
                id: "af-provenance",
                label: "",
                kind: .sentence(text: provenanceLine, tone: .muted),
                isWide: true
            )
            provenanceRow.isValueWorded = true
            groupRows.append(provenanceRow)
        }
        let detailGroups = [
            PeekDetailGroupViewModel(
                id: "g-alert-preview",
                title: kindLabel,
                rows: groupRows
            )
        ]

        return PeekKindPayload(
            kind: .alert,
            accessibilityLabel: "\(sentence), \(kindLabel)",
            bodyHeight: bodyHeight,
            usesScrollShadowOnActiveTab: false,
            titleBar: titleBar,
            head: emptyHead,
            tabRow: tabRow,
            stage: Self.emptyStage,
            optionTimeLeftStrip: nil,
            overviewFacts: marketFacts,
            severalTable: nil,
            bookTab: nil,
            newsItems: [],
            newsSourceCaption: nil,
            detailGroups: detailGroups,
            commandBar: cmdBar,
            footer: PeekFooterViewModel(isVisible: false, text: ""),
            openReturnAction: openAction,
            alertPreview: alertPreview,
            isWorded: true
        )
    }

    // MARK: - Chart Specification Across All 44 AlertKindId Cases

    private struct ChartSpec {
        let level: Double?
        let rangeLow: Double?
        let rangeHigh: Double?
        let indicator: PeekAlertChartIndicator
    }

    private static func chartSpecification(
        for rule: AlertRule,
        alertContext: AlertSubjectContext,
        catalog: AlertKindCatalog
    ) -> ChartSpec {
        let params = rule.condition.parameters
        switch rule.condition.kind {
        case .risesAbove, .fallsBelow:
            let px = params.number(for: .value) ?? rule.chartLevelPrice
            return ChartSpec(level: validPositive(px), rangeLow: nil, rangeHigh: nil, indicator: .none)

        case .bidRisesAbove, .askFallsBelow:
            let px = params.number(for: .value) ?? rule.chartLevelPrice
            return ChartSpec(level: validPositive(px), rangeLow: nil, rangeHigh: nil, indicator: .none)

        case .entersRange:
            let range = catalog.chartRangeZone(for: .entersRange, parameters: params, context: alertContext)
            return ChartSpec(level: nil, rangeLow: range?.low, rangeHigh: range?.high, indicator: .none)

        case .breaksTodayHigh, .breaksTodayLow, .crossesPreviousClose,
             .backToMyCost, .positionPnLAbove, .positionPnLBelow, .nearMyStop, .losesMoreThanToday,
             .stockNearStrike, .stockCrossesBreakeven:
            let px = catalog.chartLevelPrice(for: rule.condition.kind, parameters: params, context: alertContext)
                ?? rule.chartLevelPrice
            return ChartSpec(level: validPositive(px), rangeLow: nil, rangeHigh: nil, indicator: .none)

        case .movingAverage:
            let n = params.int(for: .period, default: 20) ?? 20
            return ChartSpec(level: nil, rangeLow: nil, rangeHigh: nil, indicator: .movingAverage(period: n, exponential: false))

        case .exponentialMovingAverage:
            let n = params.int(for: .period, default: 20) ?? 20
            return ChartSpec(level: nil, rangeLow: nil, rangeHigh: nil, indicator: .movingAverage(period: n, exponential: true))

        case .rsi:
            let threshold = params.number(for: .value) ?? 70.0
            return ChartSpec(level: nil, rangeLow: nil, rangeHigh: nil, indicator: .rsi(period: 14, threshold: threshold))

        case .macd:
            return ChartSpec(level: nil, rangeLow: nil, rangeHigh: nil, indicator: .macd(fast: 12, slow: 26, signal: 9))

        case .bollinger:
            return ChartSpec(level: nil, rangeLow: nil, rangeHigh: nil, indicator: .bollinger(period: 20, width: 2.0))

        case .kdj:
            return ChartSpec(level: nil, rangeLow: nil, rangeHigh: nil, indicator: .kdj(period: 9, kSmooth: 3, dSmooth: 3))

        // No price line on the underlying chart for percent, fast-move, volume, option-contract, account, and event alerts.
        case .upMoreThanPct, .downMoreThanPct,
             .fastRise, .fastFall, .pullbackFromHigh, .bounceFromLow,
             .volumeAbove, .usualFiveMinVolume, .turnoverAbove, .bidSizeAbove, .askSizeAbove,
             .deltaBeyond, .impliedVolAbove, .impliedVolBelow, .daysBeforeExpiry, .optionPriceAbove, .optionPriceBelow,
             .accountDayPnLAbove, .accountDayPnLBelow, .marginCushionBelow,
             .haltedOrResumed, .newHeadline, .reminderAtTime:
            return ChartSpec(level: nil, rangeLow: nil, rangeHigh: nil, indicator: .none)
        }
    }

    // MARK: - Facts Section

    private static func buildMarketFacts(
        isAccount: Bool,
        isOption: Bool,
        isIndex: Bool,
        quote: Quote?,
        instrument: PeekInstrument?,
        decimals: Int,
        context: PeekBuildContext
    ) -> [PeekFactRowViewModel] {
        guard !isAccount else { return [] }
        let loc = context.localizer
        let lastPx = quote?.last ?? (isOption ? quote?.midpoint : nil) ?? .nan
        let low = quote?.low ?? .nan
        let high = quote?.high ?? .nan

        var rows: [PeekFactRowViewModel] = []
        if !isIndex {
            let bidText = quote?.bid.map { KeelFormat.price($0, upTo: decimals) }
            let askText = quote?.ask.map { KeelFormat.price($0, upTo: decimals) }
            let bidAskValue: String = if let bidText, let askText {
                "\(bidText) \u{00D7} \(askText)"
            } else {
                KeelFormat.emDash
            }
            let sizesValue: String = if let bidSz = quote?.bidSize, let askSz = quote?.askSize {
                "\(KeelFormat.integer(bidSz)) \u{00D7} \(KeelFormat.integer(askSz))"
            } else {
                KeelFormat.emDash
            }
            rows.append(textFact(id: "af-ba", label: loc.string("peek.alert.bidAsk"), value: bidAskValue))
            rows.append(textFact(id: "af-sz", label: loc.string("peek.fact.w.bidAskSizes"), value: sizesValue))
        }

        let hasValidRange = low.isFinite && high.isFinite && high >= low
        let dayRangeRow: PeekFactRowViewModel
        if hasValidRange {
            dayRangeRow = PeekStageBuilder.rangeFact(
                id: "af-range",
                label: loc.string("peek.fact.w.dayRange"),
                low: low,
                high: high,
                at: lastPx.isFinite ? lastPx : (low + high) * 0.5,
                decimals: decimals,
                isWide: isIndex && (quote?.volume == nil || quote?.volume == 0)
            )
        } else {
            dayRangeRow = textFact(
                id: "af-range",
                label: loc.string("peek.fact.w.dayRange"),
                value: KeelFormat.emDash,
                isWide: isIndex && (quote?.volume == nil || quote?.volume == 0)
            )
        }
        rows.append(dayRangeRow)

        if !isIndex || (quote?.volume ?? 0) > 0 {
            let volText = KeelFormat.volume(quote?.volume)
            let avgVol = isOption ? nil : (quote?.averageVolume ?? instrument?.averageVolume)
            let usualPct = PeekStageBuilder.usualVolumePercent(volume: quote?.volume, averageVolume: avgVol)
            let noteText: String? = usualPct.map { pct in
                loc.slotted("peek.alert.ofUsual", ["p": KeelFormat.integer(pct)])
            }
            rows.append(textFact(id: "af-vol", label: loc.string("portfolio.col.volume"), value: volText, note: noteText))
        }

        return rows
    }

    // MARK: - Group "Alert" Facts Across All 44 AlertKindId Cases

    private static func buildAlertFacts(
        rule: AlertRule,
        alertStatus: String,
        resolvedState: (text: String, tone: PeekSemanticTone, help: String?),
        alertContext: AlertSubjectContext,
        fastMoveChangePercent: Double?,
        underlyingQuote: Quote?,
        underlyingPrice: Double?,
        runningPrice: Double?,
        optionQuote: Quote?,
        underlyingDecimals: Int,
        optionDecimals: Int,
        catalog: AlertKindCatalog,
        engine: EngineText,
        texts: AlertTexts,
        context: PeekBuildContext
    ) -> [PeekFactRowViewModel] {
        let loc = context.localizer
        let params = rule.condition.parameters
        let isAccount = rule.subject.category == .account
        let watchesOption = rule.subject.category == .option && rule.condition.kind.watchesOptionContract

        var rows: [PeekFactRowViewModel] = []

        // First two facts: Level & Distance (price-level alerts), OR Watches & Now (non-level alerts)
        switch rule.condition.kind {
        case .risesAbove, .fallsBelow, .bidRisesAbove, .askFallsBelow,
             .breaksTodayHigh, .breaksTodayLow, .crossesPreviousClose,
             .backToMyCost, .nearMyStop,
             .stockNearStrike, .stockCrossesBreakeven,
             .optionPriceAbove, .optionPriceBelow:
            let levelPrice: Double? = {
                switch rule.condition.kind {
                case .risesAbove, .fallsBelow, .bidRisesAbove, .askFallsBelow, .optionPriceAbove, .optionPriceBelow:
                    return params.number(for: .value) ?? rule.chartLevelPrice
                default:
                    return catalog.chartLevelPrice(for: rule.condition.kind, parameters: params, context: alertContext)
                        ?? rule.chartLevelPrice
                }
            }()
            let levelDecimals = watchesOption ? optionDecimals : underlyingDecimals
            let levelText = validPositive(levelPrice).map { KeelFormat.price($0, upTo: levelDecimals) } ?? KeelFormat.emDash

            let refPrice: Double? = {
                switch rule.condition.kind {
                case .bidRisesAbove:
                    return validPositive(underlyingQuote?.bid) ?? underlyingQuote?.last
                case .askFallsBelow:
                    return validPositive(underlyingQuote?.ask) ?? underlyingQuote?.last
                case .optionPriceAbove, .optionPriceBelow:
                    return optionQuote?.midpoint ?? optionQuote?.last ?? optionQuote?.markPrice
                default:
                    return underlyingPrice
                }
            }()
            let distanceText: String = {
                if let level = validPositive(levelPrice), let cur = validPositive(refPrice) {
                    let rawPct = ((level / cur - 1.0) * 100.0 * 100.0).rounded() / 100.0
                    let english = "\(KeelFormat.decimal(abs(rawPct), decimals: 1))% \(rawPct < 0 ? "below" : "above") the market"
                    return engine.alertStatus(english)
                }
                return KeelFormat.emDash
            }()
            rows.append(textFact(id: "ag-level", label: loc.string("peek.alert.level"), value: levelText))
            rows.append(textFact(id: "ag-dist", label: loc.string("peek.alert.distance"), value: distanceText))

        case .entersRange:
            let zone = catalog.chartRangeZone(for: .entersRange, parameters: params, context: alertContext)
            let rangeText: String = if let zone {
                "\(KeelFormat.price(zone.low, upTo: underlyingDecimals)) \u{2013} \(KeelFormat.price(zone.high, upTo: underlyingDecimals))"
            } else {
                KeelFormat.emDash
            }
            let distText: String = {
                guard let zone, let last = validPositive(underlyingQuote?.last ?? runningPrice) else { return KeelFormat.emDash }
                if last > zone.high {
                    let pct = abs((zone.high / last - 1.0) * 100.0)
                    return loc.slotted("peek.alert.away", ["p": KeelFormat.decimal(pct, decimals: 1) + "%"])
                }
                if last < zone.low {
                    let pct = abs((zone.low / last - 1.0) * 100.0)
                    return loc.slotted("peek.alert.away", ["p": KeelFormat.decimal(pct, decimals: 1) + "%"])
                }
                return loc.string("peek.alert.inside")
            }()
            rows.append(textFact(id: "ag-level", label: loc.string("peek.alert.level"), value: rangeText))
            rows.append(textFact(id: "ag-dist", label: loc.string("peek.alert.distance"), value: distText))

        case .upMoreThanPct, .downMoreThanPct,
             .fastRise, .fastFall, .pullbackFromHigh, .bounceFromLow,
             .volumeAbove, .usualFiveMinVolume, .turnoverAbove, .bidSizeAbove, .askSizeAbove,
             .movingAverage, .exponentialMovingAverage, .rsi, .macd, .bollinger, .kdj,
             .positionPnLAbove, .positionPnLBelow, .losesMoreThanToday,
             .deltaBeyond, .impliedVolAbove, .impliedVolBelow, .daysBeforeExpiry,
             .accountDayPnLAbove, .accountDayPnLBelow, .marginCushionBelow,
             .haltedOrResumed, .newHeadline, .reminderAtTime:
            let watchesText = localizedKindTitle(for: rule, alertContext: alertContext, catalog: catalog, texts: texts, loc: loc)
            let nowText = bareNowValue(
                for: rule,
                alertContext: alertContext,
                fastMoveChangePercent: fastMoveChangePercent,
                now: context.clock.timestamp,
                catalog: catalog,
                loc: loc
            )
            rows.append(textFact(id: "ag-watches", label: loc.string("peek.alert.watches"), value: watchesText))
            rows.append(textFact(id: "ag-now", label: loc.string("peek.alert.now"), value: nowText))
        }

        // Last (for non-account alerts)
        if !isAccount {
            let lastValue: Double? = watchesOption
                ? (optionQuote?.last ?? optionQuote?.midpoint ?? optionQuote?.markPrice)
                : underlyingPrice
            let lastDecimals = watchesOption ? optionDecimals : underlyingDecimals
            let lastText = validPositive(lastValue).map { KeelFormat.price($0, upTo: lastDecimals) } ?? KeelFormat.emDash
            rows.append(textFact(id: "ag-last", label: loc.string("shell.col.last"), value: lastText))
        }

        // Repeat
        rows.append(textFact(id: "ag-repeat", label: loc.string("alertwin.repeat"), value: texts.repeatTitle(rule.repeatRule)))

        // State (same words and help as the list; for a plain distance status line while watching, show Watching)
        rows.append(
            textFact(
                id: "ag-state",
                label: loc.string("portfolio.col.state"),
                value: resolvedState.text,
                tone: resolvedState.tone,
                colorRole: resolvedState.tone.colorRole(riseAndFall: context.riseAndFall),
                isWide: resolvedState.text.count > 26,
                tooltip: resolvedState.help
            )
        )

        // Last sounded (only when State does not already say when it sounded)
        let stateAlreadySaysSounded = alertStatus.hasPrefix("Sounded ") || alertStatus.hasPrefix("Silenced ")
        if let lastSound = rule.sounds.last, !stateAlreadySaysSounded {
            let soundText = formattedLastSound(lastSound, kind: rule.condition.kind, now: context.clock.timestamp, engine: engine, loc: loc)
            rows.append(textFact(id: "ag-sounded", label: loc.string("peek.alert.lastSounded"), value: soundText))
        }

        // Note (if there is one)
        let trimmedNote = rule.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedNote.isEmpty {
            rows.append(textFact(id: "ag-note", label: loc.string("alertwin.note"), value: trimmedNote, isWide: true))
        }

        return rows
    }

    private static func textFact(
        id: String,
        label: String,
        value: String,
        tone: PeekSemanticTone = .plain,
        colorRole: SemanticColorRole = .neutral,
        note: String? = nil,
        isWide: Bool = false,
        tooltip: String? = nil
    ) -> PeekFactRowViewModel {
        var row = PeekFactRowViewModel(
            id: id,
            label: label,
            kind: .text(value: value, tone: tone, colorRole: colorRole, note: note, mark: nil),
            isWide: isWide,
            tooltip: tooltip
        )
        row.isValueWorded = true
        return row
    }

    private static func resolvedStateDisplay(
        rule: AlertRule,
        rawStatus: String,
        remark: String?,
        engine: EngineText,
        loc: Localizer
    ) -> (text: String, tone: PeekSemanticTone, help: String?) {
        let translatedRemark = remark.map { engine.alertStatus($0) }
        let isPlainDistance = rule.isEnabled && (
            rawStatus.contains("% above the market") || rawStatus.contains("% below the market")
        )
        let text: String
        if isPlainDistance {
            text = rawStatus.contains("Delayed 15 min")
                ? loc.string("alerts.status.watchingDelayed")
                : loc.string("alerts.status.watching")
        } else if rawStatus.isEmpty {
            text = loc.string(rule.isEnabled ? "alerts.status.watching" : "alerts.status.off")
        } else {
            text = engine.alertStatus(rawStatus)
        }

        let tone: PeekSemanticTone
        if !rule.isEnabled {
            tone = .muted
        } else if rawStatus == AlertEvaluator.noLineStatus || rawStatus.hasPrefix("Not watching") {
            tone = .warn
        } else {
            tone = .plain
        }

        let help = (translatedRemark == text) ? nil : translatedRemark
        return (text, tone, help)
    }

    private static func localizedKindTitle(
        for rule: AlertRule,
        alertContext: AlertSubjectContext,
        catalog: AlertKindCatalog,
        texts: AlertTexts,
        loc: Localizer
    ) -> String {
        let raw = texts.kindTitle(rule.condition.kind, parameters: rule.condition.parameters, context: alertContext, catalog: catalog)
        if loc.language == .simplifiedChinese && rule.condition.kind == .bollinger {
            return raw.replacingOccurrences(of: "Bollinger", with: "BOLL")
        }
        return raw
    }

    /// Returns the bare live value for the `Now` fact row across all non-level alert kinds (no repeated label words, no `$`, `A164`).
    private static func bareNowValue(
        for rule: AlertRule,
        alertContext: AlertSubjectContext,
        fastMoveChangePercent: Double?,
        now: Date,
        catalog: AlertKindCatalog,
        loc: Localizer
    ) -> String {
        let v = catalog.resolvedParameters(for: rule.condition.kind, overrides: rule.condition.parameters, context: alertContext)
        let last = alertContext.quote?.last

        func indicatorSeriesBars() -> [Bar] {
            let raw = alertContext.fiveMinuteBars
            guard !raw.isEmpty else { return [] }
            let targetInterval = rule.condition.indicatorBarInterval
            if raw.allSatisfy({ $0.interval == targetInterval }) {
                return raw
            }
            if targetInterval == .hour1 {
                var grouped: [Int: Bar] = [:]
                var order: [Int] = []
                for b in raw {
                    let bucket = Int(floor(b.timestamp.timeIntervalSince1970 / 3600.0))
                    if let cur = grouped[bucket] {
                        grouped[bucket] = Bar(
                            timestamp: cur.timestamp,
                            open: cur.open,
                            high: max(cur.high, b.high),
                            low: min(cur.low, b.low),
                            close: b.close,
                            volume: cur.volume + b.volume,
                            interval: .hour1,
                            session: b.session
                        )
                    } else {
                        order.append(bucket)
                        grouped[bucket] = Bar(
                            timestamp: b.timestamp,
                            open: b.open,
                            high: b.high,
                            low: b.low,
                            close: b.close,
                            volume: b.volume,
                            interval: .hour1,
                            session: b.session
                        )
                    }
                }
                let hours = order.compactMap { grouped[$0] }
                return hours.isEmpty ? raw : hours
            }
            return raw
        }

        switch rule.condition.kind {
        case .upMoreThanPct, .downMoreThanPct:
            guard let chgPct = alertContext.quote?.changePercent, chgPct.isFinite else { return KeelFormat.emDash }
            return KeelFormat.percent(chgPct, decimals: 2, signed: true)

        case .fastRise, .fastFall:
            guard let pct = fastMoveChangePercent, pct.isFinite else { return KeelFormat.emDash }
            return KeelFormat.percent(pct, decimals: 2, signed: true)

        case .pullbackFromHigh:
            guard let last, let high = alertContext.quote?.high, high > 0 else { return KeelFormat.emDash }
            let pct = max(0.0, (1.0 - last / high) * 100.0)
            return loc.slotted("peek.alert.belowHigh", ["p": KeelFormat.decimal(pct, decimals: 1) + "%"])

        case .bounceFromLow:
            guard let last, let low = alertContext.quote?.low, low > 0 else { return KeelFormat.emDash }
            let pct = max(0.0, (last / low - 1.0) * 100.0)
            return loc.slotted("peek.alert.aboveLow", ["p": KeelFormat.decimal(pct, decimals: 1) + "%"])

        case .volumeAbove:
            guard let vol = alertContext.quote?.volume else { return KeelFormat.emDash }
            return KeelFormat.volume(vol)

        case .usualFiveMinVolume:
            guard let barVol = alertContext.fiveMinuteBars.last?.volume, barVol > 0 else { return KeelFormat.emDash }
            return KeelFormat.volume(barVol)

        case .turnoverAbove:
            guard let vol = alertContext.quote?.volume,
                  let px = alertContext.quote?.vwap ?? alertContext.quote?.last else { return KeelFormat.emDash }
            return AlertKindCatalog.formatBigReading(Double(vol) * px)

        case .bidSizeAbove:
            guard let sz = alertContext.quote?.bidSize else { return KeelFormat.emDash }
            return KeelFormat.integer(sz)

        case .askSizeAbove:
            guard let sz = alertContext.quote?.askSize else { return KeelFormat.emDash }
            return KeelFormat.integer(sz)

        case .movingAverage:
            let n = v.int(for: .period, default: 20) ?? 20
            let lvl = Indicators.ma(alertContext.dailyBars, period: n).compactMap({ $0 }).last
                ?? AlertKindCatalog.liveDailyMovingAverageThreshold(
                    dailyBars: alertContext.dailyBars,
                    period: n,
                    exponential: false,
                    forTradeDate: alertContext.currentTradeDate
                )
            guard let lvl else { return KeelFormat.emDash }
            return alertContext.subject.priceText(lvl)

        case .exponentialMovingAverage:
            let n = v.int(for: .period, default: 20) ?? 20
            let lvl = Indicators.ema(alertContext.dailyBars, period: n).compactMap({ $0 }).last
                ?? AlertKindCatalog.liveDailyMovingAverageThreshold(
                    dailyBars: alertContext.dailyBars,
                    period: n,
                    exponential: true,
                    forTradeDate: alertContext.currentTradeDate
                )
            guard let lvl else { return KeelFormat.emDash }
            return alertContext.subject.priceText(lvl)

        case .rsi:
            let bars = indicatorSeriesBars()
            guard let lastRSI = Indicators.rsi(bars, period: 14).compactMap({ $0 }).last else {
                return KeelFormat.emDash
            }
            return KeelFormat.decimal(lastRSI, decimals: 0)

        case .macd:
            let bars = indicatorSeriesBars()
            guard let lastMACD = Indicators.macd(bars, fast: 12, slow: 26, signal: 9).last else {
                return KeelFormat.emDash
            }
            return KeelFormat.signed(lastMACD.dif, decimals: 2)

        case .bollinger:
            let bars = indicatorSeriesBars()
            guard let lastBB = Indicators.bollinger(bars, period: 20, width: 2.0, useSampleStdDev: false).compactMap({ $0 }).last else {
                return KeelFormat.emDash
            }
            return "\(alertContext.subject.priceText(lastBB.lower)) \u{2013} \(alertContext.subject.priceText(lastBB.upper))"

        case .kdj:
            let bars = indicatorSeriesBars()
            guard let lastKDJ = Indicators.kdj(bars, period: 9, kSmooth: 3, dSmooth: 3).last else {
                return KeelFormat.emDash
            }
            return "K \(KeelFormat.decimal(lastKDJ.k, decimals: 0)) \u{00B7} D \(KeelFormat.decimal(lastKDJ.d, decimals: 0))"

        case .positionPnLAbove, .positionPnLBelow:
            guard let pos = alertContext.position, pos.quantity != 0, let last else { return KeelFormat.emDash }
            let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
            let pnl = (last - pos.averagePrice) * scale
            return KeelFormat.signed(pnl, decimals: 2)

        case .losesMoreThanToday:
            guard let pos = alertContext.position,
                  pos.quantity != 0,
                  let last,
                  let prev = alertContext.quote?.previousClose else { return KeelFormat.emDash }
            let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
            let todayPnL = (last - prev) * scale
            return KeelFormat.signed(todayPnL, decimals: 2)

        case .deltaBeyond:
            guard let delta = alertContext.optionQuote?.greeks?.delta ?? alertContext.position?.greeks?.delta else {
                return KeelFormat.emDash
            }
            return KeelFormat.decimal(delta, decimals: 2)

        case .impliedVolAbove, .impliedVolBelow:
            guard let iv = alertContext.optionQuote?.greeks?.impliedVolatility
                ?? alertContext.optionQuote?.optionImpliedVolatility
                ?? alertContext.position?.greeks?.impliedVolatility else {
                return KeelFormat.emDash
            }
            return KeelFormat.decimal(iv * 100.0, decimals: 1) + "%"

        case .daysBeforeExpiry:
            let dte = alertContext.resolvedDaysToExpiry
            if dte == 1 {
                return loc.slotted("alertwin.now.inOneDay", ["n": "1"])
            }
            return loc.slotted("alertwin.now.inDays", ["n": KeelFormat.integer(dte)])

        case .accountDayPnLAbove, .accountDayPnLBelow:
            guard let acct = alertContext.account, !acct.missing.contains(.dayPnL) else { return KeelFormat.emDash }
            return KeelFormat.signed(acct.dayPnL, decimals: 2)

        case .marginCushionBelow:
            guard let acct = alertContext.account, !acct.missing.contains(.excessLiquidity) else { return KeelFormat.emDash }
            return KeelFormat.decimal(acct.computedCushionPercent, decimals: 0) + "%"

        case .haltedOrResumed:
            return (alertContext.quote?.isHalted == true)
                ? loc.string("trade.halted")
                : loc.string("peek.alert.trading")

        case .newHeadline:
            let providers = alertContext.newsProviders.prefix(3).joined(separator: ", ")
            return providers.isEmpty ? KeelFormat.emDash : providers

        case .reminderAtTime:
            return loc.formattedTime(of: now)

        case .risesAbove, .fallsBelow, .bidRisesAbove, .askFallsBelow, .entersRange,
             .breaksTodayHigh, .breaksTodayLow, .crossesPreviousClose,
             .backToMyCost, .nearMyStop, .stockNearStrike, .stockCrossesBreakeven,
             .optionPriceAbove, .optionPriceBelow:
            return KeelFormat.emDash
        }
    }

    private static func formattedLastSound(
        _ sound: AlertSoundRecord,
        kind: AlertKindId,
        now: Date,
        engine: EngineText,
        loc: Localizer
    ) -> String {
        let local = loc.clock.wallTime(of: sound.timestamp)
        let localToday = loc.clock.wallTime(of: now).date
        let shownTime = loc.clock.time(minute: local.minuteOfDay)
        let time: String
        if local.date == localToday {
            time = shownTime
        } else {
            let days = WorkspaceDayNames(language: loc.language)
            let isThisWeek = (1...6).contains(localToday.calendarDays(from: local.date))
            let dayText = isThisWeek ? days.weekday(local.date) : days.date(local.date)
            time = "\(dayText) \(shownTime)"
        }
        let isEvent = kind == .newHeadline || kind == .haltedOrResumed || kind == .reminderAtTime
        guard !sound.formattedValue.isEmpty, kind != .reminderAtTime else {
            return time
        }
        if isEvent {
            let eventText: String
            if kind == .haltedOrResumed {
                if sound.formattedValue == "Halted" {
                    eventText = loc.string("trade.halted")
                } else {
                    eventText = engine.alertStatus(sound.formattedValue)
                }
            } else {
                eventText = sound.formattedValue
            }
            return loc.slotted("notifications.fact.eventAtPlain", ["t": time, "event": eventText])
        }
        return loc.slotted("notifications.fact.soundAtPlain", ["t": time, "v": sound.formattedValue])
    }

    private static func validPositive(_ value: Double?) -> Double? {
        guard let value, value.isFinite, value > 0 else { return nil }
        return value
    }

    private static var emptyStage: PeekStageViewModel {
        PeekStageViewModel(
            geometry: PeekPanelMetrics.stageGeometry,
            plotBox: PeekPanelMetrics.stageGeometry.plot,
            isLineSeries: false,
            isCandleSeries: false,
            isCustomNonPricePlot: false,
            isPastTradeDate: false,
            linePath: "",
            areaPath: "",
            upBodyPath: "",
            downBodyPath: "",
            upWickPath: "",
            downWickPath: "",
            bands: [],
            sessionHeaders: [],
            separatorPaths: [],
            gridPaths: [],
            xLabels: [],
            levels: [],
            rail: [],
            isRailCapacityExceeded: false,
            markers: [],
            verticalLines: [],
            customPaths: [],
            hasNowDot: false,
            nowX: 0,
            nowY: 0,
            frame: nil,
            cancelledSpanMarks: nil,
            statusText: nil
        )
    }
}
