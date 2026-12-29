import Foundation
import KeelDomain
import KeelStorage

/// Semantic direction/favorability tone for a Market Strip cell (`strip.js` `good ? 'up' : 'down'`).
///
/// For standard equities, ETFs, and indices (`SPX`, `NDX`, `RUT`), rising prices (`changePercent >= 0`) are `.favorable`.
/// For `VIX` (`isInverse == true`), rising prices mean rising market fear and resolve to `.adverse` (shown in red by default).
public enum MarketStripSemanticTone: String, Sendable, Hashable, Codable, CaseIterable {
    case favorable = "up"
    case adverse = "down"
    /// No change is known yet.
    case neutral = "none"
}

/// Concrete display color polarity after applying `RiseAndFallColorChoice` (`greenUp` vs `redUp` / `ud-swap`).
public enum MarketStripColorRole: String, Sendable, Hashable, Codable, CaseIterable {
    case green
    case red
    case neutral
}

/// Small inline status pill shown next to a Market Strip symbol (`ETF`, `Closed`, or `Delayed`).
public enum MarketStripCellTag: String, Sendable, Hashable, Codable, CaseIterable {
    case etf
    case closed
    /// The price is the last close: the stock has not traded today.
    case close
    case delayed
    /// No price of this moment comes, and the tag says why.
    case noPrice
}

/// Presentation state for one ticker cell on the read-only Market Strip (`FEATURE-SPEC.md` §1 & §9.1, `HOURS-SPEC.md` §3, `strip.js`).
public struct MarketStripItemViewModel: Sendable, Hashable, Codable, Identifiable {
    /// Configured slot symbol (e.g. `"SPX"`, `"NDX"`, `"RUT"`, `"VIX"`, or a user-chosen stock/ETF).
    public let baseSymbol: String
    /// Displayed symbol at the active session (`"SPY"`, `"QQQ"`, `"IWM"` outside regular hours for `SPX/NDX/RUT`; otherwise `baseSymbol`).
    public let displaySymbol: String
    public let name: String
    /// `nil` until IB has sent a quote; the cell shows a dash.
    public let lastPrice: Double?
    public let change: Double?
    public let changePercent: Double?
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
    /// The price of this cell stands still; the tooltip says since when and why.
    public var isFrozen = false
    public let isReadOnlyIndex: Bool
    public let isSelectedInPeek: Bool
    /// Optional `36 × 14` pt intraday sparkline (`nil` when `Settings › Market Strip › Mini chart` is off or when `isClosed` is true, `strip.js` line 13).
    public let miniChart: SparklineGeometry?
    public let tooltip: String
    public let accessibilityLabel: String

    public var id: String { baseSymbol }
    public var isProxyETF: Bool { proxyForSymbol != nil }
}

/// What the broker has said about one symbol of the strip, or about the ETF that stands in for it.
public struct MarketStripInstrument: Sendable, Hashable {
    /// `nil` until IB has named the contract.
    public let contract: Contract?
    public let quote: Quote?
    /// Prices of today's regular hours, or of the replayed day up to its moment; empty when they are not there.
    public let chart: [Double]
    /// One sentence when IB Gateway refuses the symbol.
    public let refusal: String?
    /// Why there is no price of this moment (`A94`).
    let why: PriceReason?

    public init(contract: Contract?, quote: Quote? = nil, chart: [Double] = [], refusal: String? = nil) {
        self.init(contract: contract, quote: quote, chart: chart, refusal: refusal, why: nil)
    }

    init(contract: Contract?, quote: Quote?, chart: [Double], refusal: String?, why: PriceReason?) {
        self.why = why
        self.contract = contract
        self.quote = quote
        self.chart = chart
        self.refusal = refusal
    }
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
    /// What stands at the end of the strip while its prices stand still or do not come.
    public var frozenText: String?
    public let accessibilityLabel: String

    public init(
        isVisible: Bool,
        showMiniCharts: Bool,
        session: SessionKind,
        items: [MarketStripItemViewModel],
        isFrozen: Bool,
        frozenTooltip: String?,
        accessibilityLabel: String
    ) {
        self.isVisible = isVisible
        self.showMiniCharts = showMiniCharts
        self.session = session
        self.items = items
        self.isFrozen = isFrozen
        self.frozenTooltip = frozenTooltip
        self.accessibilityLabel = accessibilityLabel
    }

    /// Computes the deterministic `MarketStripViewModel` for live or replayed moments across regular and extended/night sessions.
    public static func build(
        settings: KeelSettings,
        timestamp: Date,
        replayMoment: ReplayMoment?,
        instruments: [String: MarketStripInstrument] = [:],
        isConnected: Bool = true,
        areServersAway: Bool = false,
        lostConnectionTimeText: String? = nil,
        isPeekOpen: Bool = false,
        peekSelectedIndexSymbol: String? = nil,
        noPricesSince: Date? = nil,
        schedule: SessionSchedule = .usEquities,
        localizer: Localizer = .english
    ) -> MarketStripViewModel {
        let a11y = AccessibilityLabels(localizer: localizer)
        let session = schedule.session(at: timestamp)

        guard settings.showMarketStrip else {
            return MarketStripViewModel(
                isVisible: false,
                showMiniCharts: settings.showMarketStripMiniChart,
                session: session,
                items: [],
                isFrozen: false,
                frozenTooltip: nil,
                accessibilityLabel: a11y.marketStripLabel()
            )
        }

        let isReplaying = replayMoment != nil
        // One mark for the whole strip when nothing in it moves; otherwise each cell has its own.
        let shownQuotes = isReplaying ? [] : settings.marketStripSymbols.compactMap { instruments[SymbolDirectory.normalizeSymbol($0)]?.quote }.filter(\.hasPrice)
        let standing = shownQuotes.compactMap(\.standstill)
        let isFrozen = !isReplaying && (!isConnected || !standing.isEmpty && standing.count == shownQuotes.count)
        let frozenTip: String?
        if isConnected, isFrozen, let first = standing.max(by: { ($0.since ?? .distantPast) < ($1.since ?? .distantPast) }) {
            frozenTip = localizer.standingHelp(first, now: timestamp)
        } else if isFrozen {
            // Without a time no connection has stood yet.
            frozenTip = lostConnectionTimeText.map { localizer.format(areServersAway ? "strip.serversAwayTooltip" : "strip.frozenTooltip", $0) }
                ?? localizer.string("toolbar.notConnected")
        } else {
            frozenTip = nil
        }

        // One reason for all of them stands once, at the end of the strip.
        let shownSymbols = settings.marketStripSymbols.prefix(KeelSettings.maxMarketStripSymbols).map(SymbolDirectory.normalizeSymbol)
        let whys = shownSymbols.filter { !$0.isEmpty }.map { instruments[$0]?.why }
        let sharedWhy = isReplaying || !isConnected ? nil : whys.first.flatMap { $0 }.flatMap { first in whys.allSatisfy { $0 == first } ? first : nil }

        let outsideRegular = (session != .regular)
        let adverseColorWord = settings.riseAndFall.isSwapped
            ? localizer.string("strip.color.green")
            : localizer.string("strip.color.red")

        var builtItems: [MarketStripItemViewModel] = []
        for rawCode in settings.marketStripSymbols.prefix(KeelSettings.maxMarketStripSymbols) {
            let code = SymbolDirectory.normalizeSymbol(rawCode)
            guard !code.isEmpty else { continue }

            let own = instruments[code]
            let isIndex = own?.contract?.kind == .index
            // Outside regular hours an index stands still: its ETF stands in for it, or the cell says `Closed`.
            let proxySym = outsideRegular && isIndex ? own?.contract?.proxyETFSymbol : nil
            let displaySym = proxySym ?? code
            let shown = proxySym.map { instruments[$0] } ?? own
            let quote = shown?.quote
            // Before the open IB Gateway says of an index no more than its close (NDX, `GATEWAY-FACTS.md`): it stands, as that of a
            // closed market, without a change.
            let isOnlyClose = quote?.closeWithoutTrade != nil
            let last = quote?.last ?? (isOnlyClose ? quote?.previousClose : nil)
            let chgPct = quote?.changePercent
            let isShownIndex = isIndex && proxySym == nil
            // VIX has hours of its own: a value that moves now is no value of the close (`A116`).
            let movesNow = isShownIndex && !isReplaying && quote?.isFreshValue(at: timestamp) == true
            let isClosed = isOnlyClose || isIndex && outsideRegular && !movesNow && (proxySym == nil || session == .closed)
            let isDelayed = !isReplaying && quote?.feedKind.isDelayed == true
            let isInverse = Contract.risesWithFear(code)
            let isRising = (chgPct ?? 0) >= 0
            let tone: MarketStripSemanticTone = abs(chgPct ?? 0) < 0.005 ? .neutral : (isInverse ? !isRising : isRising) ? .favorable : .adverse

            let why = isReplaying || sharedWhy != nil ? nil : shown?.why
            let tag: MarketStripCellTag?
            if why != nil, !isClosed {
                tag = .noPrice
            } else if isOnlyClose, !isShownIndex, session != .closed {
                tag = .close
            } else if isDelayed, !isClosed || (proxySym != nil && !isOnlyClose) {
                tag = .delayed
            } else if proxySym != nil, !isOnlyClose {
                tag = .etf
            } else if isClosed {
                tag = .closed
            } else {
                tag = nil
            }
            let tagText = tag == .noPrice ? why.map(localizer.words) : localizedTagText(tag, localizer: localizer)

            let points = shown?.chart ?? []
            let mini: SparklineGeometry? = settings.showMarketStripMiniChart && !isClosed && !points.isEmpty
                ? ChartGeometry.spark(
                    values: points,
                    width: miniChartWidth,
                    height: miniChartHeight,
                    baseline: quote?.previousClose
                )
                : nil

            let displayName = shown?.contract?.name.flatMap { $0.isEmpty ? nil : $0 } ?? displaySym
            let isIndexDisplay = isIndex && proxySym == nil
            let standstill = isReplaying || quote?.hasPrice != true ? nil : quote?.standstill
            let itself = shown?.refusal ?? (tag == .close ? localizer.closeHelp(quote, symbol: displaySym) : nil) ?? buildTooltip(
                name: displayName,
                proxyForSymbol: proxySym != nil ? code : nil,
                isClosed: isClosed,
                isInverse: isInverse && chgPct != nil,
                isRising: isRising,
                adverseColorWord: adverseColorWord,
                isReadOnlyIndex: isIndexDisplay,
                localizer: localizer
            )
            let delayedTip = tag == .delayed && shown?.refusal == nil ? localizer.string("ticket.mark.delayedHelp") : nil
            let withDelayed = delayedTip.map { "\(itself)\n\($0)" } ?? itself
            let tip = standstill.map { "\(withDelayed)\n\(localizer.standingHelp($0, now: timestamp))" } ?? withDelayed
            let decimals = isIndexDisplay ? 2 : KeelFormat.priceDecimals(last)
            let fmtLast = isIndexDisplay ? KeelFormat.decimal(last, decimals: 2) : KeelFormat.price(last)
            let fmtPct = KeelFormat.percent(chgPct, decimals: 2)

            builtItems.append(
                MarketStripItemViewModel(
                    baseSymbol: code,
                    displaySymbol: displaySym,
                    name: displayName,
                    lastPrice: last,
                    change: quote?.change,
                    changePercent: chgPct,
                    decimals: decimals,
                    formattedLast: fmtLast,
                    formattedChangePercent: fmtPct,
                    isInverse: isInverse,
                    isRising: isRising,
                    tone: tone,
                    colorRole: resolveColorRole(tone: tone, riseAndFall: settings.riseAndFall),
                    tag: tag,
                    tagText: tagText,
                    proxyForSymbol: proxySym != nil ? code : nil,
                    isClosed: isClosed,
                    isDelayed: isDelayed,
                    isFrozen: isFrozen || standstill != nil,
                    isReadOnlyIndex: isIndexDisplay,
                    isSelectedInPeek: isPeekOpen && isIndexDisplay && (peekSelectedIndexSymbol == displaySym),
                    miniChart: mini,
                    tooltip: tip,
                    accessibilityLabel: a11y.marketStripCellLabel(
                        displaySymbol: displaySym,
                        tagText: tagText,
                        formattedLast: fmtLast,
                        formattedChangePercent: fmtPct,
                        isFrozen: isFrozen || standstill != nil,
                        standingHelp: isConnected ? standstill.map { localizer.standingHelp($0, now: timestamp) } : nil
                    )
                )
            )
        }

        // Nothing is frozen where no price has ever stood.
        let endText = sharedWhy.map(localizer.words) ?? (isFrozen && builtItems.contains { $0.lastPrice != nil } ? localizer.string("phrase.frozen") : nil)
            ?? noPricesSince.map { _ in localizer.string("strip.noPrices") }
        var built = MarketStripViewModel(
            isVisible: true,
            showMiniCharts: settings.showMarketStripMiniChart,
            session: session,
            items: builtItems,
            isFrozen: isFrozen || sharedWhy != nil || noPricesSince != nil,
            frozenTooltip: sharedWhy.map { localizer.sentence($0, now: timestamp) } ?? frozenTip
                ?? noPricesSince.map { localizer.format("strip.noPrices.help", localizer.standingTime($0, now: timestamp)) },
            accessibilityLabel: [a11y.marketStripLabel(), sharedWhy.map(localizer.words)].compactMap(\.self).spokenList()
        )
        built.frozenText = endText
        return built
    }

    // MARK: - Helpers

    private static func resolveColorRole(
        tone: MarketStripSemanticTone,
        riseAndFall: RiseAndFallColorChoice
    ) -> MarketStripColorRole {
        switch (tone, riseAndFall.isSwapped) {
        case (.neutral, _):
            return .neutral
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
        case .close: return localizer.string("quote.close")
        case .delayed: return localizer.string("strip.delayedTag")
        case .noPrice: return nil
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
