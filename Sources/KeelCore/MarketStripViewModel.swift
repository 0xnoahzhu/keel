import Foundation
import KeelDomain
import KeelStorage
import KeelSimulate

/// Semantic direction/favorability tone for a Market Strip cell (`strip.js` `good ? 'up' : 'down'`).
///
/// For standard equities, ETFs, and indices (`SPX`, `NDX`, `RUT`), rising prices (`changePercent >= 0`) are `.favorable`.
/// For `VIX` (`isInverse == true`), rising prices mean rising market fear and resolve to `.adverse` (shown in red by default).
public enum MarketStripSemanticTone: String, Sendable, Hashable, Codable, CaseIterable {
    case favorable = "up"
    case adverse = "down"
}

/// Concrete display color polarity after applying `RiseAndFallColorChoice` (`greenUp` vs `redUp` / `ud-swap`).
public enum MarketStripColorRole: String, Sendable, Hashable, Codable, CaseIterable {
    case green
    case red
}

/// Small inline status pill shown next to a Market Strip symbol (`ETF`, `Closed`, or `Delayed`).
public enum MarketStripCellTag: String, Sendable, Hashable, Codable, CaseIterable {
    case etf
    case closed
    case delayed
}

/// Presentation state for one ticker cell on the read-only Market Strip (`FEATURE-SPEC.md` §1 & §9.1, `HOURS-SPEC.md` §3, `strip.js`).
public struct MarketStripItemViewModel: Sendable, Hashable, Codable, Identifiable {
    /// Configured slot symbol (e.g. `"SPX"`, `"NDX"`, `"RUT"`, `"VIX"`, or a user-chosen stock/ETF).
    public let baseSymbol: String
    /// Displayed symbol at the active session (`"SPY"`, `"QQQ"`, `"IWM"` outside regular hours for `SPX/NDX/RUT`; otherwise `baseSymbol`).
    public let displaySymbol: String
    public let name: String
    public let lastPrice: Double
    public let change: Double
    public let changePercent: Double
    public let decimals: Int
    public let formattedLast: String
    public let formattedChangePercent: String
    public let isInverse: Bool
    public let isRising: Bool
    public let tone: MarketStripSemanticTone
    public let colorRole: MarketStripColorRole
    public let tag: MarketStripCellTag?
    public let tagText: String?
    public let proxyForSymbol: String?
    public let isClosed: Bool
    public let isDelayed: Bool
    public let isReadOnlyIndex: Bool
    public let isSelectedInPeek: Bool
    /// Optional `36 × 14` pt intraday sparkline (`nil` when `Settings › Market Strip › Mini chart` is off or when `isClosed` is true, `strip.js` line 13).
    public let miniChart: SparklineGeometry?
    public let tooltip: String
    public let accessibilityLabel: String

    public var id: String { baseSymbol }
    public var isProxyETF: Bool { proxyForSymbol != nil }
}

/// Immutable presentation snapshot of the top Market Strip (`FEATURE-SPEC.md` §1 & §9.1, `ANSWERS.md` Q5, `strip.js`).
public struct MarketStripViewModel: Sendable, Hashable, Codable {
    public static let miniChartWidth: Double = 36.0
    public static let miniChartHeight: Double = 14.0
    public static let miniChartSampleCount: Int = 24

    public let isVisible: Bool
    public let showMiniCharts: Bool
    public let session: SessionKind
    public let items: [MarketStripItemViewModel]
    public let isFrozen: Bool
    public let frozenTooltip: String?
    public let editButtonTitle: String
    public let accessibilityLabel: String

    public init(
        isVisible: Bool,
        showMiniCharts: Bool,
        session: SessionKind,
        items: [MarketStripItemViewModel],
        isFrozen: Bool,
        frozenTooltip: String?,
        editButtonTitle: String,
        accessibilityLabel: String
    ) {
        self.isVisible = isVisible
        self.showMiniCharts = showMiniCharts
        self.session = session
        self.items = items
        self.isFrozen = isFrozen
        self.frozenTooltip = frozenTooltip
        self.editButtonTitle = editButtonTitle
        self.accessibilityLabel = accessibilityLabel
    }

    /// Computes the deterministic `MarketStripViewModel` for live or replayed moments across regular and extended/night sessions.
    public static func build(
        settings: KeelSettings,
        timestamp: Date,
        replayMoment: ReplayMoment?,
        simulationTick: Int = 0,
        quotesByContractId: [String: Quote] = [:],
        isConnected: Bool = true,
        lostConnectionTimeText: String? = nil,
        isPeekOpen: Bool = false,
        peekSelectedIndexSymbol: String? = nil,
        localizer: Localizer = .english
    ) -> MarketStripViewModel {
        let a11y = AccessibilityLabels(localizer: localizer)
        let session = resolveSession(timestamp: timestamp, replayMoment: replayMoment)

        guard settings.showMarketStrip else {
            return MarketStripViewModel(
                isVisible: false,
                showMiniCharts: settings.showMarketStripMiniChart,
                session: session,
                items: [],
                isFrozen: false,
                frozenTooltip: nil,
                editButtonTitle: localizer.string("strip.edit"),
                accessibilityLabel: a11y.marketStripLabel()
            )
        }

        let isReplaying = replayMoment != nil
        let isFrozen = !isConnected && !isReplaying
        let frozenTip: String?
        if isFrozen {
            let sinceText = lostConnectionTimeText ?? PhraseBook.easternClockLabel(for: timestamp)
            frozenTip = localizer.format("strip.frozenTooltip", sinceText)
        } else {
            frozenTip = nil
        }

        let wall = EasternWallTime(date: timestamp)
        let calDayOffset = replayMoment?.calendarDayOffset ?? min(0, wall.calendarDate.mockDayOffset)
        let calMinuteET = replayMoment?.calendarMinuteET ?? wall.minuteOfDay
        let sparkDayOffset = replayMoment?.tradeDayOffset ?? 0

        let canonicalIndexCells = CanonicalMarket.marketStrip(
            tick: simulationTick,
            minuteET: calMinuteET,
            dayOffset: calDayOffset
        )
        let outsideRegular = (session != .regular)

        let configuredSymbols = Array(settings.marketStripSymbols.prefix(KeelSettings.maxMarketStripSymbols))
        let adverseColorWord = settings.riseAndFall.isSwapped
            ? localizer.string("strip.color.green")
            : localizer.string("strip.color.red")

        var builtItems: [MarketStripItemViewModel] = []
        builtItems.reserveCapacity(configuredSymbols.count)

        for rawCode in configuredSymbols {
            let code = (try? Contract.normalizeUSSymbol(rawCode))
                ?? rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            guard !code.isEmpty else { continue }

            if let canonicalCell = canonicalIndexCells.first(where: { $0.baseSymbol == code }) {
                // Ensure session-driven proxy override holds even on dates outside CanonicalMarket's 2026 calendar.
                let baseInst = CanonicalMarket.instrument(for: code)
                let proxySym = outsideRegular ? baseInst?.proxyETFSymbol : nil
                let displaySym = proxySym ?? code
                let activeInst = CanonicalMarket.instrument(for: displaySym)
                let activeContract = CanonicalMarket.contract(for: displaySym)
                let liveQuote: Quote? = isReplaying ? nil : activeContract.flatMap { quotesByContractId[$0.id] }

                let isClosed = (outsideRegular && proxySym == nil) || session == .closed
                let last: Double
                let chg: Double
                let chgPct: Double
                if !isClosed, let q = liveQuote, let qLast = q.last {
                    last = qLast
                    chg = q.change ?? canonicalCell.change
                    chgPct = q.changePercent ?? canonicalCell.changePercent
                } else if displaySym == canonicalCell.symbol {
                    last = canonicalCell.last
                    chg = canonicalCell.change
                    chgPct = canonicalCell.changePercent
                } else if let q = BarGenerator.quote(symbol: displaySym, tick: simulationTick), let qLast = q.last {
                    last = qLast
                    chg = q.change ?? 0.0
                    chgPct = q.changePercent ?? 0.0
                } else {
                    last = activeInst?.last ?? canonicalCell.last
                    chg = 0.0
                    chgPct = activeInst?.changePercent ?? canonicalCell.changePercent
                }

                let isDelayed = (!isReplaying) && ((liveQuote?.feedKind.isDelayed == true) || (activeInst?.feedKind.isDelayed == true))
                let isInverse = (code == "VIX")
                let isRising = chgPct >= 0.0
                let isFavorable = isInverse ? !isRising : isRising
                let tone: MarketStripSemanticTone = isFavorable ? .favorable : .adverse
                let colorRole = resolveColorRole(tone: tone, riseAndFall: settings.riseAndFall)

                let tag: MarketStripCellTag?
                if proxySym != nil {
                    tag = .etf
                } else if isClosed {
                    tag = .closed
                } else if isDelayed {
                    tag = .delayed
                } else {
                    tag = nil
                }
                let tagText = localizedTagText(tag, localizer: localizer)

                let mini: SparklineGeometry?
                if settings.showMarketStripMiniChart && !isClosed {
                    let sparkVals = BarGenerator.sparkline(
                        symbol: displaySym,
                        count: miniChartSampleCount,
                        dayOffset: sparkDayOffset
                    )
                    let prevClose = BarGenerator.dayStats(symbol: displaySym, dayOffset: sparkDayOffset)?.previousClose
                        ?? activeInst?.previousClose
                    mini = sparkVals.isEmpty ? nil : ChartGeometry.spark(
                        values: sparkVals,
                        width: miniChartWidth,
                        height: miniChartHeight,
                        baseline: prevClose
                    )
                } else {
                    mini = nil
                }

                let displayName = activeInst?.name ?? canonicalCell.name
                let isIndexDisplay = (activeInst?.kind == .index)
                let tip = buildTooltip(
                    name: displayName,
                    proxyForSymbol: proxySym != nil ? code : nil,
                    isClosed: isClosed,
                    isInverse: isInverse,
                    isRising: isRising,
                    adverseColorWord: adverseColorWord,
                    isReadOnlyIndex: isIndexDisplay,
                    localizer: localizer
                )
                let fmtLast = KeelFormat.decimal(last, decimals: canonicalCell.decimals)
                let fmtPct = KeelFormat.percent(chgPct, decimals: 2)
                let isSelected = isPeekOpen && isIndexDisplay && (peekSelectedIndexSymbol == displaySym)

                builtItems.append(
                    MarketStripItemViewModel(
                        baseSymbol: code,
                        displaySymbol: displaySym,
                        name: displayName,
                        lastPrice: last,
                        change: chg,
                        changePercent: chgPct,
                        decimals: canonicalCell.decimals,
                        formattedLast: fmtLast,
                        formattedChangePercent: fmtPct,
                        isInverse: isInverse,
                        isRising: isRising,
                        tone: tone,
                        colorRole: colorRole,
                        tag: tag,
                        tagText: tagText,
                        proxyForSymbol: proxySym != nil ? code : nil,
                        isClosed: isClosed,
                        isDelayed: isDelayed,
                        isReadOnlyIndex: isIndexDisplay,
                        isSelectedInPeek: isSelected,
                        miniChart: mini,
                        tooltip: tip,
                        accessibilityLabel: a11y.marketStripCellLabel(
                            displaySymbol: displaySym,
                            tagText: tagText,
                            formattedLast: fmtLast,
                            formattedChangePercent: fmtPct,
                            isFrozen: isFrozen
                        )
                    )
                )
            } else {
                // User-added US stock or ETF on the Market Strip (`strip.js` line 11).
                let inst = CanonicalMarket.instrument(for: code)
                let contract = CanonicalMarket.contract(for: code) ?? (try? Contract.stock(code))
                let liveQuote: Quote? = isReplaying ? nil : contract.flatMap { quotesByContractId[$0.id] }

                let quote: Quote?
                if let replayMoment {
                    if let px = BarGenerator.price(
                        symbol: code,
                        dayOffset: replayMoment.calendarDayOffset,
                        minuteET: replayMoment.calendarMinuteET
                    ) {
                        let stats = BarGenerator.dayStats(symbol: code, dayOffset: replayMoment.tradeDayOffset)
                        let pc = stats?.previousClose ?? inst?.previousClose ?? px
                        quote = Quote(symbol: code, last: px, previousClose: pc, lastTradeTimestamp: timestamp)
                    } else {
                        quote = nil
                    }
                } else {
                    quote = liveQuote ?? BarGenerator.quote(symbol: code, tick: simulationTick)
                }

                guard let resolvedLast = quote?.last ?? inst?.last else {
                    continue
                }
                let prevClose = quote?.previousClose ?? inst?.previousClose ?? resolvedLast
                let chg = quote?.change ?? (resolvedLast - prevClose)
                let chgPct = quote?.changePercent
                    ?? (prevClose > 0 ? ((resolvedLast - prevClose) / prevClose * 100.0) : (inst?.changePercent ?? 0.0))
                let isRising = chgPct >= 0.0
                let tone: MarketStripSemanticTone = isRising ? .favorable : .adverse
                let colorRole = resolveColorRole(tone: tone, riseAndFall: settings.riseAndFall)
                let isDelayed = (!isReplaying) && ((quote?.feedKind.isDelayed == true) || (inst?.feedKind.isDelayed == true))
                let tag: MarketStripCellTag? = isDelayed ? .delayed : nil
                let tagText = localizedTagText(tag, localizer: localizer)

                let mini: SparklineGeometry?
                if settings.showMarketStripMiniChart {
                    let sparkVals = BarGenerator.sparkline(
                        symbol: code,
                        count: miniChartSampleCount,
                        dayOffset: sparkDayOffset
                    )
                    mini = sparkVals.isEmpty ? nil : ChartGeometry.spark(
                        values: sparkVals,
                        width: miniChartWidth,
                        height: miniChartHeight,
                        baseline: prevClose
                    )
                } else {
                    mini = nil
                }

                let displayName = inst?.name ?? code
                let fmtLast = KeelFormat.decimal(resolvedLast, decimals: 2)
                let fmtPct = KeelFormat.percent(chgPct, decimals: 2)

                builtItems.append(
                    MarketStripItemViewModel(
                        baseSymbol: code,
                        displaySymbol: code,
                        name: displayName,
                        lastPrice: resolvedLast,
                        change: chg,
                        changePercent: chgPct,
                        decimals: 2,
                        formattedLast: fmtLast,
                        formattedChangePercent: fmtPct,
                        isInverse: false,
                        isRising: isRising,
                        tone: tone,
                        colorRole: colorRole,
                        tag: tag,
                        tagText: tagText,
                        proxyForSymbol: nil,
                        isClosed: false,
                        isDelayed: isDelayed,
                        isReadOnlyIndex: false,
                        isSelectedInPeek: false,
                        miniChart: mini,
                        tooltip: displayName,
                        accessibilityLabel: a11y.marketStripCellLabel(
                            displaySymbol: code,
                            tagText: tagText,
                            formattedLast: fmtLast,
                            formattedChangePercent: fmtPct,
                            isFrozen: isFrozen
                        )
                    )
                )
            }
        }

        return MarketStripViewModel(
            isVisible: true,
            showMiniCharts: settings.showMarketStripMiniChart,
            session: session,
            items: builtItems,
            isFrozen: isFrozen,
            frozenTooltip: frozenTip,
            editButtonTitle: localizer.string("strip.edit"),
            accessibilityLabel: a11y.marketStripLabel()
        )
    }

    // MARK: - Helpers

    private static func resolveSession(timestamp: Date, replayMoment: ReplayMoment?) -> SessionKind {
        if let replayMoment {
            return BarGenerator.session(
                dayOffset: replayMoment.calendarDayOffset,
                minuteET: replayMoment.calendarMinuteET
            )
        }
        let wall = EasternWallTime(date: timestamp)
        let mockOffset = wall.calendarDate.mockDayOffset
        if mockOffset <= 0 && mockOffset >= -BarGenerator.maxHistoricalDailyBars {
            return BarGenerator.session(dayOffset: mockOffset, minuteET: wall.minuteOfDay)
        }
        return SessionSchedule.usEquities.session(at: timestamp)
    }

    private static func resolveColorRole(
        tone: MarketStripSemanticTone,
        riseAndFall: RiseAndFallColorChoice
    ) -> MarketStripColorRole {
        switch (tone, riseAndFall.isSwapped) {
        case (.favorable, false), (.adverse, true):
            return .green
        case (.adverse, false), (.favorable, true):
            return .red
        }
    }

    private static func localizedTagText(_ tag: MarketStripCellTag?, localizer: Localizer) -> String? {
        guard let tag else { return nil }
        switch tag {
        case .etf: return localizer.string("strip.etfTag")
        case .closed: return localizer.string("strip.closedTag")
        case .delayed: return localizer.string("strip.delayedTag")
        }
    }

    private static func buildTooltip(
        name: String,
        proxyForSymbol: String?,
        isClosed: Bool,
        isInverse: Bool,
        isRising: Bool,
        adverseColorWord: String,
        isReadOnlyIndex: Bool,
        localizer: Localizer
    ) -> String {
        if let proxyForSymbol {
            return localizer.format("strip.proxyTooltip", name, proxyForSymbol)
        }
        if isClosed {
            return localizer.format("strip.closedTooltip", name)
        }
        if isInverse {
            if isRising {
                return localizer.format("strip.vixRisingTooltip", name, adverseColorWord)
            }
            return localizer.format("strip.vixFallingTooltip", name)
        }
        if isReadOnlyIndex {
            return localizer.format("strip.indexReadOnlyTooltip", name)
        }
        return name
    }
}
