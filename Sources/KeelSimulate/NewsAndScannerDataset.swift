import Foundation
import KeelDomain

/// Deterministic news providers, 16 market-colour headlines & articles, 2 IB bulletins, and 6 canonical market scanners (`keel-data.js` + `KD-FIX.md`).
public enum NewsAndScannerDataset: Sendable {
    // MARK: - News Providers, Headlines, Articles, and Bulletins

    /// Canonical news providers included free with IB (`KD.PROV`).
    public static let providers: [NewsProvider] = [
        NewsProvider(code: "BRFG", name: "Briefing.com", isIncludedFree: true),
        NewsProvider(code: "BRFUPDN", name: "Briefing.com Analyst Actions", isIncludedFree: true),
        NewsProvider(code: "DJNL", name: "Dow Jones", isIncludedFree: true)
    ]

    private static let providerNamesByCode: [String: String] = Dictionary(
        uniqueKeysWithValues: providers.map { ($0.code, $0.name) }
    )

    private struct RawHeadlineEntry: Sendable {
        let id: String
        let dayOffset: Int
        let minuteET: Int
        let providerCode: String
        let symbols: [String]
        let headline: String
    }

    private static let rawHeadlines: [RawHeadlineEntry] = [
        RawHeadlineEntry(id: "h1", dayOffset: 0, minuteET: 820, providerCode: "BRFG", symbols: ["SPY", "QQQ"], headline: "Midday: major indices hold their gains as the rally broadens"),
        RawHeadlineEntry(id: "h2", dayOffset: 0, minuteET: 775, providerCode: "DJNL", symbols: ["NVDA", "AMD", "AVGO", "TSM"], headline: "Semiconductors lead the Nasdaq higher at midday"),
        RawHeadlineEntry(id: "h3", dayOffset: 0, minuteET: 730, providerCode: "BRFG", symbols: ["AAPL"], headline: "Apple shares lag as the rest of large-cap technology advances"),
        RawHeadlineEntry(id: "h4", dayOffset: 0, minuteET: 695, providerCode: "DJNL", symbols: [], headline: "Volatility index edges up even as stocks climb"),
        RawHeadlineEntry(id: "h5", dayOffset: 0, minuteET: 665, providerCode: "BRFG", symbols: ["IWM"], headline: "Small caps join the advance; Russell 2000 up more than 1%"),
        RawHeadlineEntry(id: "h6", dayOffset: 0, minuteET: 630, providerCode: "DJNL", symbols: ["TLT"], headline: "Long-dated Treasury ETF dips in early trade"),
        RawHeadlineEntry(id: "h7", dayOffset: 0, minuteET: 602, providerCode: "BRFUPDN", symbols: [], headline: "Analyst actions: morning summary of rating and price-target changes"),
        RawHeadlineEntry(id: "h8", dayOffset: 0, minuteET: 576, providerCode: "BRFG", symbols: ["SPY", "QQQ"], headline: "Opening bell: stocks open higher with technology out front"),
        RawHeadlineEntry(id: "h9", dayOffset: 0, minuteET: 525, providerCode: "BRFG", symbols: [], headline: "Pre-market: index ETFs point to a firmer open"),
        RawHeadlineEntry(id: "h10", dayOffset: 0, minuteET: 430, providerCode: "DJNL", symbols: [], headline: "Early pre-market: index ETFs trade higher after the overnight session"),
        RawHeadlineEntry(id: "h11", dayOffset: -1, minuteET: 980, providerCode: "BRFG", symbols: ["SPY", "QQQ"], headline: "Closing summary: large caps end a quiet session slightly lower as small caps edge up"),
        RawHeadlineEntry(id: "h12", dayOffset: -1, minuteET: 915, providerCode: "DJNL", symbols: ["MSFT"], headline: "Software shares slip into the close"),
        RawHeadlineEntry(id: "h13", dayOffset: -1, minuteET: 810, providerCode: "BRFG", symbols: ["NVDA", "AMD"], headline: "Chip stocks mixed in afternoon trade as the Nasdaq slips"),
        RawHeadlineEntry(id: "h14", dayOffset: -1, minuteET: 680, providerCode: "DJNL", symbols: ["TSLA"], headline: "Automakers mixed at midday; Tesla little changed"),
        RawHeadlineEntry(id: "h15", dayOffset: -1, minuteET: 605, providerCode: "BRFUPDN", symbols: [], headline: "Analyst actions: mid-morning summary of rating changes"),
        RawHeadlineEntry(id: "h16", dayOffset: -1, minuteET: 578, providerCode: "BRFG", symbols: [], headline: "Opening bell: a quiet start as traders wait for direction")
    ]

    /// All 16 canonical headlines (`h1`..`h16`) in newest-first order (`KD.NEWS`).
    public static let allHeadlines: [NewsHeadline] = rawHeadlines.map { entry in
        toNewsHeadline(entry, querySymbol: nil)
    }

    private static func toNewsHeadline(_ entry: RawHeadlineEntry, querySymbol: String?) -> NewsHeadline {
        let providerName = providerNamesByCode[entry.providerCode] ?? entry.providerCode
        let mentions = querySymbol.map { entry.symbols.contains($0) } ?? false
        return NewsHeadline(
            id: entry.id,
            articleId: entry.id,
            providerCode: entry.providerCode,
            providerName: providerName,
            timestamp: BarGenerator.easternTimestamp(dayOffset: entry.dayOffset, minuteET: entry.minuteET),
            dayOffset: entry.dayOffset,
            minuteET: entry.minuteET,
            timeLabel: KeelFormat.timeOfDay(minute: entry.minuteET),
            headline: entry.headline,
            relatedSymbols: entry.symbols,
            directlyMentionsQuerySymbol: mentions
        )
    }

    /// Returns headlines mentioning `symbol` newest-first followed by market-wide headlines newest-first (`KD.news`).
    ///
    /// When `symbol` is `nil` or empty, returns all headlines newest-first up to `limit`. An index has none.
    public static func headlines(symbol rawSymbol: String? = nil, limit: Int = 5) -> [NewsHeadline] {
        let maxItems = max(0, limit)
        guard maxItems > 0 else { return [] }

        let sorted = rawHeadlines.sorted { lhs, rhs in
            if lhs.dayOffset != rhs.dayOffset {
                return lhs.dayOffset > rhs.dayOffset
            }
            return lhs.minuteET > rhs.minuteET
        }

        let trimmed = rawSymbol?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty else {
            return Array(sorted.prefix(maxItems)).map { toNewsHeadline($0, querySymbol: nil) }
        }
        let query = (try? Contract.normalizeUSSymbol(trimmed)) ?? trimmed.uppercased()
        // As IB answers for SPX, NDX, RUT and VIX (`GATEWAY-FACTS.md`).
        guard CanonicalMarket.contract(for: query)?.kind != .index else { return [] }
        let direct = sorted.filter { $0.symbols.contains(query) }
        let marketWide = sorted.filter { $0.symbols.isEmpty }
        return Array((direct + marketWide).prefix(maxItems)).map { toNewsHeadline($0, querySymbol: query) }
    }

    /// Builds the full 2–3 paragraph market-colour article for `articleId` (`h1`..`h16`), agreeing with `KD-FIX` price levels (`KD.article`).
    public static func article(id articleId: String) -> NewsArticleBody? {
        let trimmed = articleId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let h = rawHeadlines.first(where: { $0.id == trimmed }) else {
            return nil
        }
        let d = h.dayOffset
        let c = BarGenerator.closeMinuteET(dayOffset: d)
        let m = min(h.minuteET, c)
        let isOpen = m >= 570
        let prevDay = BarGenerator.previousTradingDay(before: d)
        let prevCloseMin = BarGenerator.closeMinuteET(dayOffset: prevDay)

        func changeString(_ sym: String) -> String {
            guard let nowPx = BarGenerator.price(symbol: sym, dayOffset: d, minuteET: m),
                  let basePx = BarGenerator.price(symbol: sym, dayOffset: prevDay, minuteET: prevCloseMin),
                  basePx > 0 else {
                return KeelFormat.emDash
            }
            return KeelFormat.percent((nowPx / basePx - 1.0) * 100.0, decimals: 2)
        }

        func levelAndChange(_ sym: String) -> String {
            let px = BarGenerator.price(symbol: sym, dayOffset: d, minuteET: m)
            return "\(KeelFormat.decimal(px, decimals: 2)) (\(changeString(sym)))"
        }

        var paragraphs: [String] = []
        if isOpen {
            let prefix = (h.minuteET >= c) ? "At the close" : "At \(KeelFormat.timeOfDay(minute: m)) ET"
            paragraphs.append(
                "\(prefix) the S&P 500 stood at \(levelAndChange("SPX")), the Nasdaq 100 at \(levelAndChange("NDX")) and the Russell 2000 at \(levelAndChange("RUT"))."
            )
        } else {
            paragraphs.append(
                "At \(KeelFormat.timeOfDay(minute: m)) ET, before the open, SPY traded at \(levelAndChange("SPY")) and QQQ at \(levelAndChange("QQQ")) against their previous closes."
            )
        }

        for sym in h.symbols.prefix(2) {
            let name = CanonicalMarket.rawInstrumentSpec(for: sym)?.name ?? sym
            if isOpen, let range = BarGenerator.regularRange(symbol: sym, dayOffset: d, untilMinuteET: m) {
                paragraphs.append(
                    "\(name) (\(sym)) was at \(levelAndChange(sym)), in a range of \(KeelFormat.decimal(range.low, decimals: 2)) to \(KeelFormat.decimal(range.high, decimals: 2)) on \(KeelFormat.volume(range.volume)) shares."
                )
            } else {
                paragraphs.append(
                    "\(name) (\(sym)) traded at \(levelAndChange(sym)) before the open."
                )
            }
        }

        if paragraphs.count < 2 {
            if h.providerCode == "BRFUPDN" {
                paragraphs.append(
                    "The summary lists rating and price-target changes as the provider sent them; Keel shows the text without comment."
                )
            } else if isOpen {
                paragraphs.append("The VIX volatility index read \(levelAndChange("VIX")).")
            } else {
                let vixPx = BarGenerator.price(symbol: "VIX", dayOffset: d, minuteET: m)
                paragraphs.append("The VIX volatility index last closed at \(KeelFormat.decimal(vixPx, decimals: 2)).")
            }
        }

        let providerName = providerNamesByCode[h.providerCode] ?? h.providerCode
        return NewsArticleBody(
            id: h.id,
            articleId: h.id,
            providerCode: h.providerCode,
            providerName: providerName,
            timestamp: BarGenerator.easternTimestamp(dayOffset: h.dayOffset, minuteET: h.minuteET),
            dayOffset: h.dayOffset,
            minuteET: h.minuteET,
            timeLabel: KeelFormat.timeOfDay(minute: h.minuteET),
            headline: h.headline,
            relatedSymbols: h.symbols,
            paragraphs: paragraphs
        )
    }

    /// Provider-checked article lookup matching `KeelBroker.newsArticle(providerCode:articleId:)`.
    public static func article(providerCode: String, articleId: String) throws(BrokerError) -> NewsArticleBody {
        let cleanedProvider = providerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let body = article(id: articleId), body.providerCode == cleanedProvider else {
            throw .articleNotFound(providerCode: cleanedProvider, articleId: articleId)
        }
        return body
    }

    /// Canonical IB system and exchange bulletins (`KD.BULLETINS`).
    public static let bulletins: [ExchangeBulletin] = [
        ExchangeBulletin(
            id: "b1",
            kind: .system,
            timestamp: BarGenerator.easternTimestamp(dayOffset: 0, minuteET: 485),
            dayOffset: 0,
            minuteET: 485,
            title: "IB Gateway restarts every night at 11:45 PM ET",
            text: "Keel reconnects by itself within two minutes; working orders stay live at IBKR."
        ),
        ExchangeBulletin(
            id: "b2",
            kind: .exchange,
            timestamp: BarGenerator.easternTimestamp(dayOffset: -1, minuteET: 1_010),
            dayOffset: -1,
            minuteET: 1_010,
            title: "Holiday schedule: early close Thu Dec 24, closed Fri Dec 25",
            text: "US stock markets close at 1:00 PM ET on Dec 24 and stay closed on Dec 25."
        )
    ]

    // MARK: - IB Market Scanners (`KD.SCANNER_NAMES`, `KD.SCANNERS`)

    /// The 6 canonical IB market scanner presets (`KD.SCANNER_NAMES`).
    public static let scannerDescriptors: [ScannerDescriptor] = [
        ScannerDescriptor(code: "TOP_PERC_GAIN", displayName: "Top % gainers"),
        ScannerDescriptor(code: "TOP_PERC_LOSE", displayName: "Top % losers"),
        ScannerDescriptor(code: "MOST_ACTIVE", displayName: "Most active"),
        ScannerDescriptor(code: "HOT_BY_VOLUME", displayName: "Hot by volume"),
        ScannerDescriptor(code: "TOP_OPEN_PERC_GAIN", displayName: "Gap up at the open"),
        ScannerDescriptor(code: "HIGH_OPT_IMP_VOLAT", displayName: "Highest option IV")
    ]

    /// Evaluates a canonical market scanner (`TOP_PERC_GAIN`, `TOP_PERC_LOSE`, `MOST_ACTIVE`, `HOT_BY_VOLUME`, `TOP_OPEN_PERC_GAIN`, `HIGH_OPT_IMP_VOLAT`), defaulting to `8` rows (`KD.SCANNERS`) and capped at IB's `50`-row scanner limit.
    public static func runScanner(
        code rawCode: String,
        tick rawTick: Int = 0,
        limit: Int = 8
    ) throws(BrokerError) -> [ScannerRow] {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard scannerDescriptors.contains(where: { $0.code == code }) else {
            throw .scannerNotFound(code: code)
        }
        let maxRows = KDMath.clampInt(limit, 0, BrokerDataBudget.defaultScannerRowsLimit)
        guard maxRows > 0 else { return [] }

        let k = max(0, rawTick)
        let usualShare = BarGenerator.usualVolumeShareByCanonicalNow

        struct Candidate {
            let symbol: String
            let name: String
            let contract: Contract
            let last: Double
            let prevClose: Double
            let changePct: Double
            let volume: Int
            let iv: Double
            let openGapPct: Double
            let usualVolumeMultiple: Double
        }

        var candidates: [Candidate] = []
        candidates.reserveCapacity(CanonicalMarket.dataKitStockAndETFSymbols.count)
        for sym in CanonicalMarket.dataKitStockAndETFSymbols {
            guard let spec = CanonicalMarket.rawInstrumentSpec(for: sym),
                  let contract = CanonicalMarket.contract(for: sym),
                  let q = BarGenerator.quote(symbol: sym, tick: k) else {
                continue
            }
            let last = q.last ?? spec.last
            let chgPct = (k == 0)
                ? spec.chgPercent
                : (BarGenerator.quoteChangePercent(symbol: sym, tick: k) ?? spec.chgPercent)
            let vol = q.volume ?? 0
            let openPx = q.open ?? last
            let openGap = KDMath.rd((openPx / spec.prevClose - 1.0) * 100.0, 2)
            let usualRatio = spec.averageVolume > 0
                ? KDMath.rd(Double(vol) / (Double(spec.averageVolume) * usualShare), 2)
                : 0.0
            candidates.append(
                Candidate(
                    symbol: sym,
                    name: spec.name,
                    contract: contract,
                    last: last,
                    prevClose: spec.prevClose,
                    changePct: chgPct,
                    volume: vol,
                    iv: spec.iv,
                    openGapPct: openGap,
                    usualVolumeMultiple: usualRatio
                )
            )
        }

        let sorted: [(candidate: Candidate, metric: Double, extraKind: ScannerExtraKind, extraValue: Double, extra: String)]
        switch code {
        case "TOP_PERC_GAIN":
            sorted = candidates
                .sorted { $0.changePct > $1.changePct }
                .map { c in
                    let delta = KDMath.r2(c.last - c.prevClose)
                    return (c, c.changePct, .priceChange, delta, KeelFormat.signed(delta, decimals: 2))
                }
        case "TOP_PERC_LOSE":
            sorted = candidates
                .sorted { $0.changePct < $1.changePct }
                .map { c in
                    let delta = KDMath.r2(c.last - c.prevClose)
                    return (c, c.changePct, .priceChange, delta, KeelFormat.signed(delta, decimals: 2))
                }
        case "MOST_ACTIVE":
            sorted = candidates
                .sorted { $0.volume > $1.volume }
                .map { c in
                    let dollarTurnover = KDMath.r2(Double(c.volume) * c.last)
                    return (c, Double(c.volume), .dollarVolume, dollarTurnover, "$" + KeelFormat.compact(dollarTurnover))
                }
        case "HOT_BY_VOLUME":
            sorted = candidates
                .sorted { $0.usualVolumeMultiple > $1.usualVolumeMultiple }
                .map { c in
                    (c, c.usualVolumeMultiple, .usualVolumeMultiple, c.usualVolumeMultiple, "\(KeelFormat.decimal(c.usualVolumeMultiple, decimals: 1))\u{00D7} usual volume")
                }
        case "TOP_OPEN_PERC_GAIN":
            sorted = candidates
                .sorted { $0.openGapPct > $1.openGapPct }
                .map { c in
                    (c, c.openGapPct, .openGapPercent, c.openGapPct, "Opened \(KeelFormat.percent(c.openGapPct, decimals: 2))")
                }
        case "HIGH_OPT_IMP_VOLAT":
            sorted = candidates
                .sorted { $0.iv > $1.iv }
                .map { c in
                    let pctInt = Int(KDMath.jsRound(c.iv * 100.0))
                    return (c, c.iv, .optionImpliedVolatility, c.iv, "IV \(pctInt)%")
                }
        default:
            sorted = []
        }

        return Array(sorted.prefix(maxRows)).enumerated().map { idx, item in
            ScannerRow(
                scannerCode: code,
                rank: idx + 1,
                contract: item.candidate.contract,
                symbol: item.candidate.symbol,
                name: item.candidate.name,
                last: item.candidate.last,
                changePercent: item.candidate.changePct,
                volume: item.candidate.volume,
                extraKind: item.extraKind,
                extraValue: item.extraValue,
                extraLabel: item.extra,
                metricValue: item.metric
            )
        }
    }
}
