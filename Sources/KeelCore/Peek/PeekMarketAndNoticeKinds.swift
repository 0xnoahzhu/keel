import Foundation
import KeelDomain
import KeelStorage

// MARK: - Kinds 3, 7, 8, & 10 (`QK3` Symbol, `Q-P-Contract` Option Contract, `QK8` Notification, `QK10` Index)

/// Pure presentation builders for Peek market and notification kinds
/// (`PANEL.md` §3.2 rows 3, 7, 8, and 10; `r13/kinds/{symbol,notification,index}.js`, `PANEL.md` §W.4 proved call 1).
public enum PeekMarketAndNoticeKinds: Sendable {

    private static func formatHistoricalDayLabel(_ td: TradeDate, referenceYear: Int) -> String {
        return td.year == referenceYear ? td.shortLabel : "\(td.shortLabel), \(td.year)"
    }

    // MARK: - Kind 3 (`QK3`): Stock or ETF Symbol (`PANEL.md` §3.2 row 3, `symbol.js`)

    internal static func buildSymbol(
        symbol rawSymbol: String,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let sym = (try? Contract.normalizeUSSymbol(rawSymbol)) ?? rawSymbol.uppercased()
        let inst = context.instrument(sym)
        if inst?.kind == .index {
            return buildIndex(symbol: sym, context: context)
        }

        let q = context.quote(forSymbol: sym)
        let dp = PeekStageBuilder.priceDecimals(forPrice: q.last)
        // What has not arrived is not a number: every text made of it is `—`.
        let lastPx = q.last ?? .nan
        let prevClose = q.previousClose ?? .nan
        let chg = q.change ?? (lastPx - prevClose)
        let chgPct = q.changePercent ?? (prevClose > 0 ? ((lastPx - prevClose) / prevClose) * 100.0 : .nan)
        let companyName = inst?.name ?? sym
        let kindWord = (inst?.kind == .etf) ? "ETF" : "Stock"

        let userListNames = context.watchlists
            .filter { !$0.isAutomatic && $0.scannerCode == nil && $0.symbols.contains(sym) }
            .map(\.name)

        let matchingPositions = context.positions.filter { $0.contract.symbol == sym }
        let holdsShares = matchingPositions.contains { $0.contract.kind != .option }
        let optionPosCount = matchingPositions.filter { $0.contract.kind == .option }.count
        let priceAlerts = PeekPositionKinds.activePriceAlerts(for: sym, in: context.alerts)

        // 52-week high/low and dates they were set in the 252 daily bars (`symbol.js` line 15)
        let yearBars = context.dailyBars(sym)
        let yearRange = context.week52Range(sym, quote: q)
        let w52 = (high: yearRange?.high ?? .nan, low: yearRange?.low ?? .nan)
        let hi52Bar = yearBars.max(by: { $0.high < $1.high })
        let lo52Bar = yearBars.min(by: { $0.low < $1.low })
        let refYear = context.clock.tradeDate.year
        let hi52DateText = hi52Bar.map {
            formatHistoricalDayLabel(PeekStageBuilder.calendarDate(of: $0), referenceYear: refYear)
        }
        let lo52DateText = lo52Bar.map {
            formatHistoricalDayLabel(PeekStageBuilder.calendarDate(of: $0), referenceYear: refYear)
        }

        let b5 = context.fiveMinuteBars(for: sym)
        let regHigh = q.high ?? .nan
        let regLow = q.low ?? .nan
        let todayHighBar = b5.first { bar in
            bar.session == SessionKind.regular.rawValue && abs(bar.high - regHigh) < 1e-4
        }

        let range = context.selectedRange
        let series = context.series(for: sym, range: range)
        let seriesHigh = series.bars.map(\.high).max() ?? lastPx
        let seriesLow = series.bars.map(\.low).min() ?? lastPx
        let is52HighNearSeries = (w52.high - seriesHigh) <= max(seriesHigh - seriesLow, 0.005 * lastPx)

        var levels: [PeekStageLevelSpec] = []
        if is52HighNearSeries {
            let setSuffix = hi52DateText.map { " \u{00B7} set \($0)" } ?? ""
            levels.append(
                PeekStageLevelSpec(
                    id: "hi52",
                    price: w52.high,
                    priceText: KeelFormat.decimal(w52.high, decimals: dp),
                    tone: .plain,
                    label: "52-week high",
                    line2: "\(PeekStageBuilder.awayText(price: w52.high, from: lastPx))\(setSuffix)"
                )
            )
        }
        levels.append(
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.decimal(lastPx, decimals: dp),
                tone: .last,
                label: "Last",
                line2: "\(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
            )
        )
        levels.append(
            PeekStageLevelSpec(
                id: "prev",
                price: prevClose,
                priceText: KeelFormat.decimal(prevClose, decimals: dp),
                tone: .plain,
                label: "Previous close",
                line2: "change counts from here"
            )
        )
        for al in priceAlerts {
            levels.append(
                PeekStageLevelSpec(
                    id: "alert-\(al.rule.id)",
                    price: al.price,
                    priceText: KeelFormat.decimal(al.price, decimals: dp),
                    tone: .warn,
                    label: "Alert \(al.operatorWord)",
                    line2: PeekStageBuilder.awayText(price: al.price, from: lastPx),
                    iconName: "bell"
                )
            )
        }

        var markers: [PeekStageMarkerSpec] = []
        if range == .oneDay, let hiNow = todayHighBar {
            let hw = EasternWallTime(date: hiNow.timestamp)
            markers.append(
                PeekStageMarkerSpec(
                    id: "mk-hi1d",
                    moment: PeekStageMoment(timestamp: hiNow.timestamp),
                    price: regHigh,
                    tone: .plain,
                    label: "High at \(KeelFormat.timeOfDay(minute: hw.minuteOfDay))"
                )
            )
        }
        if range == .oneYear, let hb = hi52Bar {
            let hw = EasternWallTime(date: hb.timestamp)
            let dText = formatHistoricalDayLabel(hw.calendarDate, referenceYear: refYear)
            markers.append(
                PeekStageMarkerSpec(
                    id: "mk-hi52",
                    moment: PeekStageMoment(timestamp: hb.timestamp),
                    price: w52.high,
                    tone: .plain,
                    label: "52-week high",
                    dayLabel: "52-week high \u{00B7} \(dText)"
                )
            )
        }

        let stage = PeekStageBuilder.buildPriceStage(
            bars: series.bars,
            range: range,
            mode: series.mode,
            interval: series.interval,
            levels: levels,
            markers: markers,
            statusText: series.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: dp
        )

        let openPx = q.open ?? .nan
        let vwapPx = q.vwap ?? .nan
        let openGapPct = prevClose > 0 ? ((openPx / prevClose) - 1.0) * 100.0 : .nan
        let ivText = PeekStageBuilder.percentText(q.optionImpliedVolatility ?? inst?.impliedVolatility)
        let hvText = PeekStageBuilder.percentText(q.historicalVolatility ?? inst?.historicalVolatility)
        let averageVolume = q.averageVolume ?? inst?.averageVolume
        let usualPct = PeekStageBuilder.usualVolumePercent(volume: q.volume, averageVolume: averageVolume)
        let usualText = usualPct.map { "\($0)%" } ?? KeelFormat.emDash

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            PeekStageBuilder.textFact(
                id: "f-vol",
                label: "Volume",
                value: KeelFormat.volume(q.volume),
                note: "\(usualText) of a usual day",
                tooltip: "Since 8:00 PM, against a usual whole day"
            ),
            PeekStageBuilder.rangeFact(
                id: "f-reg",
                label: "Regular range",
                low: regLow,
                high: regHigh,
                at: lastPx,
                decimals: dp,
                tooltip: "High and low of the Regular session, \(context.clock.regularHoursText(on: context.clock.tradeDate))"
            ),
            PeekStageBuilder.textFact(
                id: "f-open",
                label: "Open",
                value: KeelFormat.decimal(openPx, decimals: dp),
                note: "\(KeelFormat.percent(openGapPct, decimals: 2)) gap"
            ),
            PeekStageBuilder.textFact(
                id: "f-vwap",
                label: "VWAP",
                value: KeelFormat.decimal(vwapPx, decimals: dp),
                note: "\(PeekStageBuilder.awayText(price: vwapPx, from: lastPx)) last"
            ),
            PeekStageBuilder.textFact(
                id: "f-iv",
                label: "Implied vol.",
                value: ivText,
                note: "historical \(hvText)"
            ),
            PeekStageBuilder.rangeFact(
                id: "f-52",
                label: "52-week range",
                low: w52.low,
                high: w52.high,
                at: lastPx,
                decimals: dp,
                tooltip: "Low \(lo52DateText ?? KeelFormat.emDash), high \(hi52DateText ?? KeelFormat.emDash); the dot is the last price"
            )
        ])

        func vsExtreme(_ ref: Double) -> String {
            guard ref > 0, lastPx.isFinite else { return KeelFormat.emDash }
            let d = ((lastPx / ref) - 1.0) * 100.0
            return "\(String(format: "%.1f", abs(d)))% \(d >= 0 ? "above" : "below")"
        }

        let nightLo = b5.map(\.low).min() ?? regLow
        let nightHi = b5.map(\.high).max() ?? regHigh
        let regSessionVol = context.regularSessionVolume(sym)
        let exchangeName = inst?.primaryExchange.map(PeekStageBuilder.displayExchangeName) ?? KeelFormat.emDash
        let divText = PeekStageBuilder.dividendText(inst)
        let alertSummaryText: String
        if let firstAlert = priceAlerts.first {
            let extra = priceAlerts.count > 1 ? " +\(priceAlerts.count - 1)" : ""
            alertSummaryText = "Alert \(firstAlert.operatorWord) \(KeelFormat.decimal(firstAlert.price, decimals: dp))\(extra)"
        } else {
            alertSummaryText = "None"
        }

        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(
                id: "g-quote",
                title: "Quote",
                trailingNote: "\(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)",
                rows: [
                    PeekStageBuilder.textFact(id: "dq-ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.decimal(q.bid, decimals: dp)) \u{00D7} \(KeelFormat.decimal(q.ask, decimals: dp))"),
                    PeekStageBuilder.textFact(id: "dq-sz", label: "Sizes", value: "\(KeelFormat.integer(q.bidSize)) \u{00D7} \(KeelFormat.integer(q.askSize))"),
                    PeekStageBuilder.textFact(id: "dq-prev", label: "Previous close", value: KeelFormat.decimal(prevClose, decimals: dp)),
                    PeekStageBuilder.textFact(id: "dq-open", label: "Open", value: KeelFormat.decimal(openPx, decimals: dp)),
                    PeekStageBuilder.textFact(id: "dq-reg", label: "Regular range", value: "\(KeelFormat.decimal(regLow, decimals: dp)) \u{2013} \(KeelFormat.decimal(regHigh, decimals: dp))"),
                    PeekStageBuilder.textFact(id: "dq-night", label: "Since 8:00 PM", value: "\(KeelFormat.decimal(nightLo, decimals: dp)) \u{2013} \(KeelFormat.decimal(nightHi, decimals: dp))"),
                    PeekStageBuilder.textFact(id: "dq-vwap", label: "VWAP", value: KeelFormat.decimal(vwapPx, decimals: dp)),
                    PeekStageBuilder.textFact(id: "dq-lsz", label: "Last size", value: KeelFormat.integer(q.lastSize))
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-vol",
                title: "Volume",
                rows: [
                    PeekStageBuilder.textFact(id: "dv-since", label: "Since 8:00 PM", value: KeelFormat.volume(q.volume)),
                    PeekStageBuilder.textFact(id: "dv-reg", label: "Regular session", value: KeelFormat.volume(regSessionVol)),
                    PeekStageBuilder.textFact(id: "dv-avg", label: "Usual whole day", value: KeelFormat.volume(averageVolume)),
                    PeekStageBuilder.textFact(id: "dv-pct", label: "Share of a usual day", value: usualText)
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-year",
                title: "The year",
                rows: [
                    PeekStageBuilder.rangeFact(
                        id: "dy-52",
                        label: "52-week range",
                        low: w52.low,
                        high: w52.high,
                        at: lastPx,
                        tick: prevClose,
                        decimals: dp,
                        tooltip: "The dot is the last price, the tick the previous close",
                        isWide: true
                    ),
                    PeekStageBuilder.textFact(id: "dy-hi", label: "52-week high", value: KeelFormat.decimal(w52.high, decimals: dp), note: hi52DateText),
                    PeekStageBuilder.textFact(id: "dy-lo", label: "52-week low", value: KeelFormat.decimal(w52.low, decimals: dp), note: lo52DateText),
                    PeekStageBuilder.textFact(id: "dy-vhi", label: "Last against the high", value: vsExtreme(w52.high)),
                    PeekStageBuilder.textFact(id: "dy-vlo", label: "Last against the low", value: vsExtreme(w52.low))
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-opt",
                title: "Options and shorting",
                rows: [
                    PeekStageBuilder.textFact(id: "do-iv", label: "Implied volatility", value: ivText),
                    PeekStageBuilder.textFact(id: "do-hv", label: "Historical volatility", value: hvText),
                    PeekStageBuilder.textFact(id: "do-sh", label: "Shortable shares", value: KeelFormat.volume(q.shortableShares ?? inst?.shortableShares)),
                    PeekStageBuilder.textFact(id: "do-div", label: "Next dividend", value: divText)
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-sym",
                title: "Symbol",
                rows: [
                    PeekStageBuilder.textFact(id: "ds-ex", label: "Exchange", value: exchangeName),
                    PeekStageBuilder.textFact(id: "ds-ind", label: "Industry", value: inst?.industry ?? KeelFormat.emDash),
                    PeekStageBuilder.textFact(id: "ds-lists", label: "Your lists", value: userListNames.isEmpty ? "None" : userListNames.joined(separator: ", ")),
                    PeekStageBuilder.textFact(id: "ds-al", label: "Alerts", value: alertSummaryText)
                ]
            )
        ]

        let bookTab = PeekStageBuilder.buildBookTab(symbol: sym, context: context)
        let newsResult = PeekStageBuilder.buildNewsTab(symbol: sym, context: context)

        let tabs: [PeekTabId] = [.overview, .book, .news, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: range))

        let chgTone = PeekSemanticTone.directional(chg)
        let heldClause: String
        if holdsShares {
            heldClause = "Held"
        } else if optionPosCount > 0 {
            heldClause = "No shares \u{00B7} \(optionPosCount) \(optionPosCount == 1 ? "option position" : "option positions")"
        } else {
            heldClause = "Not held"
        }
        let listsClause = userListNames.isEmpty
            ? " \u{00B7} in no list of yours"
            : " \u{00B7} in \(userListNames.joined(separator: ", "))"

        let head = context.makeHead(
            eyebrowBold: sym,
            eyebrowMuted: companyName,
            answerValue: KeelFormat.decimal(lastPx, decimals: dp),
            answerTone: .plain,
            answerWord: PeekStageBuilder.changeText(chg, decimals: dp),
            answerWordTone: chgTone,
            pillText: chgPct.isFinite ? KeelFormat.percent(chgPct, decimals: 2) : nil,
            pillTone: PeekSemanticTone.directional(chgPct),
            sentence: "\(heldClause)\(listsClause)",
            rightColumnMode: .side,
            quotedSymbol: sym
        )

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-buy",
                    title: "Buy\u{2026}",
                    keyCap: "B",
                    tooltip: "Buy \(sym) in the order window",
                    tooltipAlignment: .leading,
                    action: .buySymbol(symbol: sym, optionContract: nil)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-sell",
                    title: "Sell\u{2026}",
                    keyCap: "S",
                    tooltip: holdsShares ? "Sell \(sym) in the order window" : "Sell \(sym) short in the order window",
                    tooltipAlignment: .center,
                    action: .sellSymbol(symbol: sym, optionContract: nil)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-alert",
                    title: "Alert\u{2026}",
                    keyCap: nil,
                    tooltip: "Make an alert on \(sym) (Keel watches it while it is open)",
                    tooltipAlignment: .center,
                    action: .openAlertWindow(symbol: sym, positionId: nil, isOptionPosition: false)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-options",
                    title: "Options",
                    keyCap: "O",
                    tooltip: "Open the \(sym) option chain",
                    tooltipAlignment: .center,
                    action: .openOptionChain(symbol: sym, focusContract: nil)
                )
            ],
            moreItems: []
        )

        let dayBefore = context.clock.schedule.previousTradingDay(before: context.clock.tradeDate)
        let closeText = KeelFormat.timeOfDay(minute: context.clock.closeMinuteET(on: dayBefore))
        let footText = "The change counts from \(dayBefore.weekday.shortName)\u{2019}s \(closeText) close; the 1D chart starts at 8:00 PM."

        return PeekKindPayload(
            kind: .symbol,
            accessibilityLabel: "Preview: \(sym), \(kindWord == "ETF" ? kindWord : kindWord.lowercased())",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "candles",
                title: sym,
                kindLabel: kindWord,
                openTooltip: "Open \(sym) on Trade"
            ),
            head: head,
            tabRow: tabRow,
            stage: stage,
            optionTimeLeftStrip: nil,
            overviewFacts: overviewFacts,
            severalTable: nil,
            bookTab: bookTab,
            newsItems: newsResult.items,
            newsSourceCaption: newsResult.sourceCaption,
            detailGroups: detailGroups,
            commandBar: cmdBar,
            footer: PeekFooterViewModel(isVisible: true, text: footText, iconName: "info"),
            openReturnAction: .openSymbolOnTrade(symbol: sym)
        )
    }

    // MARK: - Kind 7 (`Q-P-Contract`): Single Option Contract (`Payoff | Price`, `PANEL.md` §3.1–3.2 row 7 & §W.4)

    internal static func buildOptionContract(
        contract: Contract,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let und = contract.symbol
        let optSpec = contract.option
        let right = optSpec?.right ?? .call
        let isCall = (right == .call)
        let rightWord = isCall ? "Call" : "Put"
        let strike = optSpec?.strike ?? .nan
        let expiryCode = optSpec?.expiry ?? ""
        let currentTD = context.clock.tradeDate
        let expiryTD = TradeDate(yyyymmdd: expiryCode) ?? currentTD
        let dte = max(0, expiryTD.calendarDays(from: currentTD))
        let expShort = expiryTD.shortLabel
        let expLabel = expiryTD.label

        let q = context.quote(forSymbol: und)
        let spot = q.last ?? .nan
        let companyName = context.instrument(und)?.name ?? und

        let chainReading = context.market.chain(und, expiry: expiryCode)
        let chainRow = chainReading.value?.rows.first { abs($0.strike - strike) < 1e-6 }
        let chainQuote = isCall ? chainRow?.call : chainRow?.put

        let optBid = chainQuote?.bid ?? .nan
        let optAsk = chainQuote?.ask ?? .nan
        let optLast = chainQuote?.last ?? .nan
        let optMid = (optBid + optAsk) / 2.0
        let optIV = chainQuote?.impliedVolatility
        let delta = chainQuote?.delta ?? .nan
        let gamma = chainQuote?.gamma ?? .nan
        let theta = chainQuote?.theta ?? .nan
        let vega = chainQuote?.vega ?? .nan
        let optVol = chainQuote?.volume
        let optOI = chainQuote?.openInterest
        let mult = contract.multiplier
        let contractCost = optAsk * Double(mult)

        let strikeDisplay = strike.isFinite && (abs(strike.rounded() - strike) < 1e-6)
            ? KeelFormat.integer(Int(strike.rounded()))
            : KeelFormat.decimal(strike, decimals: 2)
        let contractTitle = "\(und) \(expShort) \(strikeDisplay) \(rightWord)"

        // The payoff needs the price of the contract, its volatility and the price of the stock.
        let leg: StrategyLeg?
        if let optIV, optAsk.isFinite, spot.isFinite, strike.isFinite {
            leg = StrategyLeg.option(
                right: right,
                strike: strike,
                quantity: 1,
                price: optAsk,
                bid: chainQuote?.bid,
                ask: optAsk,
                impliedVolatility: optIV,
                greeks: OptionGreeks(
                    impliedVolatility: optIV,
                    delta: chainQuote?.delta,
                    gamma: chainQuote?.gamma,
                    theta: chainQuote?.theta,
                    vega: chainQuote?.vega
                ),
                dte: Double(dte),
                expiryId: expiryCode,
                symbol: und,
                multiplier: mult
            )
        } else {
            leg = nil
        }
        let minuteNow = context.clock.calendarMinuteET
        let summary = leg.map {
            StrategyCalculator.evaluate(legs: [$0], spot: spot, iv: optIV ?? 0.0, dte: Double(dte), currentMinuteET: minuteNow)
        }
        let breakeven = summary?.breakevens.first ?? (isCall ? (strike + optAsk) : (strike - optAsk))
        let maxLoss = summary?.maxLoss ?? (-contractCost)

        let pictureMode = context.contractPictureMode
        let stage: PeekStageViewModel
        if pictureMode == .payoff, leg == nil {
            let status: String
            if let error = chainReading.error ?? context.market.refusal(und) {
                status = context.localizer.refusalSentence(error, now: context.present.now)
            } else if !context.clock.isLive {
                status = context.localizer.string("peek.chart.payoffLiveOnly")
            } else if chainReading.isReady, chainRow == nil {
                status = context.localizer.string("peek.chart.noContract")
            } else {
                status = context.localizer.string("peek.chart.waitingChain")
            }
            stage = PeekStageBuilder.buildCustomStage(yForValue: { _ in 0.0 }, levels: [], customPaths: [], statusText: status)
        } else if pictureMode == .payoff, let leg {
            let plot = PeekPanelMetrics.stageGeometry.plot
            let lowBound = ((spot * 0.90) * 100.0).rounded() / 100.0
            let highBound = ((spot * 1.10) * 100.0).rounded() / 100.0
            let pts = StrategyCalculator.payoff(
                legs: [leg],
                spot: spot,
                iv: optIV ?? 0.0,
                dte: Double(dte),
                currentMinuteET: minuteNow,
                lowPrice: lowBound,
                highPrice: highBound,
                sampleCount: 80
            )
            let pf = ChartGeometry.payoff(points: pts, box: plot)
            let vlines: [PeekStageVerticalLineSpec] = [
                PeekStageVerticalLineSpec(
                    id: "vl-strike",
                    x: pf.x(forPrice: strike),
                    tone: .plain,
                    label: "Strike \(strikeDisplay)"
                ),
                PeekStageVerticalLineSpec(
                    id: "vl-be",
                    x: pf.x(forPrice: breakeven),
                    tone: .plain,
                    label: "Breakeven \(KeelFormat.decimal(breakeven, decimals: 2))"
                ),
                PeekStageVerticalLineSpec(
                    id: "vl-today",
                    x: pf.x(forPrice: spot),
                    tone: .last,
                    label: "Today \(KeelFormat.decimal(spot, decimals: 2))"
                )
            ]
            let levels: [PeekStageLevelSpec] = [
                PeekStageLevelSpec(
                    id: "zero",
                    price: 0.0,
                    priceText: "0.00",
                    tone: .plain,
                    label: "Zero",
                    line2: isCall ? "above it the call gains" : "below it the put gains"
                ),
                PeekStageLevelSpec(
                    id: "maxloss",
                    price: maxLoss,
                    priceText: KeelFormat.signed(maxLoss, decimals: 2),
                    tone: .down,
                    label: "Max loss",
                    line2: isCall ? "at or below \(strikeDisplay) at expiry" : "at or above \(strikeDisplay) at expiry"
                )
            ]
            let customPaths: [PeekStageCustomPath] = [
                PeekStageCustomPath(id: "pf-profit", path: pf.profit, style: .payoffGain),
                PeekStageCustomPath(id: "pf-loss", path: pf.loss, style: .payoffLoss),
                PeekStageCustomPath(id: "pf-today", path: pf.today, style: .line3),
                PeekStageCustomPath(id: "pf-expiry", path: pf.expiry, style: .line1)
            ]
            stage = PeekStageBuilder.buildCustomStage(
                yForValue: { pf.y(forValue: $0) },
                yTickYs: pf.yTicks.map(\.y),
                xLabels: pf.xTicks.map { PeekStageXAxisLabel(x: $0.x, label: $0.label) },
                verticalLines: vlines,
                levels: levels,
                customPaths: customPaths
            )
        } else {
            let series = context.series(for: und, range: .oneDay)
            let levels: [PeekStageLevelSpec] = [
                PeekStageLevelSpec(
                    id: "last",
                    price: spot,
                    priceText: KeelFormat.decimal(spot, decimals: 2),
                    tone: .last,
                    label: "Last",
                    line2: "\(und) \u{00B7} \(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
                ),
                PeekStageLevelSpec(
                    id: "strike",
                    price: strike,
                    priceText: KeelFormat.decimal(strike, decimals: 2),
                    tone: .plain,
                    label: "Strike",
                    line2: PeekStageBuilder.awayText(price: strike, from: spot)
                ),
                PeekStageLevelSpec(
                    id: "be",
                    price: breakeven,
                    priceText: KeelFormat.decimal(breakeven, decimals: 2),
                    tone: .avg,
                    label: "Breakeven",
                    line2: PeekStageBuilder.awayText(price: breakeven, from: spot)
                )
            ]
            stage = PeekStageBuilder.buildPriceStage(
                bars: series.bars,
                range: .oneDay,
                mode: series.mode,
                interval: series.interval,
                levels: levels,
                statusText: series.statusText,
                currentTradeDate: context.clock.tradeDate,
                decimals: 2
            )
        }

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            PeekStageBuilder.textFact(
                id: "f-ba",
                label: "Bid \u{00D7} ask",
                value: "\(KeelFormat.decimal(optBid, decimals: 2)) \u{00D7} \(KeelFormat.decimal(optAsk, decimals: 2))"
            ),
            PeekStageBuilder.textFact(id: "f-last", label: "Last", value: KeelFormat.decimal(optLast, decimals: 2)),
            PeekStageBuilder.textFact(id: "f-iv", label: "Implied vol.", value: PeekStageBuilder.percentText(optIV)),
            PeekStageBuilder.textFact(
                id: "f-delta",
                label: "Delta",
                value: KeelFormat.decimal(delta, decimals: 2),
                note: "\u{0398} \(KeelFormat.decimal(theta, decimals: 2))"
            ),
            PeekStageBuilder.textFact(
                id: "f-oi",
                label: "Open interest",
                value: KeelFormat.integer(optOI),
                note: "vol \(KeelFormat.integer(optVol))"
            ),
            PeekStageBuilder.textFact(
                id: "f-be",
                label: "Breakeven",
                value: KeelFormat.decimal(breakeven, decimals: 2),
                note: "\(dte) \(dte == 1 ? "day" : "days") left"
            )
        ])

        let maxProfitText: String
        if let summary {
            maxProfitText = summary.unlimitedProfit
                ? "Unlimited"
                : (summary.maxProfit.map { KeelFormat.signed($0, decimals: 2) } ?? "Unlimited")
        } else {
            maxProfitText = KeelFormat.emDash
        }

        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(
                id: "g-quote",
                title: "Contract",
                rows: [
                    PeekStageBuilder.textFact(id: "dc-ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.decimal(optBid, decimals: 2)) \u{00D7} \(KeelFormat.decimal(optAsk, decimals: 2))"),
                    PeekStageBuilder.textFact(id: "dc-mid", label: "Mid", value: KeelFormat.decimal(optMid, decimals: 3)),
                    PeekStageBuilder.textFact(id: "dc-last", label: "Last", value: KeelFormat.decimal(optLast, decimals: 2)),
                    PeekStageBuilder.textFact(id: "dc-cost", label: "Cost of 1 contract", value: KeelFormat.decimal(contractCost, decimals: 2)),
                    PeekStageBuilder.textFact(id: "dc-vol", label: "Volume", value: KeelFormat.integer(optVol)),
                    PeekStageBuilder.textFact(id: "dc-oi", label: "Open interest", value: KeelFormat.integer(optOI))
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-greeks",
                title: "Greeks",
                trailingNote: "a contract, from IB",
                rows: [
                    PeekStageBuilder.textFact(id: "dg-d", label: "Delta", value: KeelFormat.decimal(delta, decimals: 2)),
                    PeekStageBuilder.textFact(id: "dg-g", label: "Gamma", value: KeelFormat.decimal(gamma, decimals: 3)),
                    PeekStageBuilder.textFact(id: "dg-t", label: "Theta", value: KeelFormat.decimal(theta, decimals: 2)),
                    PeekStageBuilder.textFact(id: "dg-v", label: "Vega", value: KeelFormat.decimal(vega, decimals: 2)),
                    PeekStageBuilder.textFact(id: "dg-iv", label: "Implied volatility", value: PeekStageBuilder.percentText(optIV))
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-expiry",
                title: "At expiry",
                rows: [
                    PeekStageBuilder.textFact(id: "de-exp", label: "Expires", value: expLabel),
                    PeekStageBuilder.textFact(id: "de-dte", label: "Days left", value: "\(dte)"),
                    PeekStageBuilder.textFact(id: "de-k", label: "Strike", value: KeelFormat.decimal(strike, decimals: 2)),
                    PeekStageBuilder.textFact(id: "de-be", label: "Breakeven", value: KeelFormat.decimal(breakeven, decimals: 2)),
                    PeekStageBuilder.signedFact(id: "de-loss", label: "Max loss (1 bought)", value: maxLoss, decimals: 2, riseAndFall: context.riseAndFall),
                    PeekStageBuilder.textFact(id: "de-gain", label: "Max profit (1 bought)", value: maxProfitText)
                ]
            )
        ]

        let tabRow = context.makeTabRow(
            tabs: [.overview, .details],
            chartTabs: [.overview],
            rangeMode: .contractPicture(selected: pictureMode)
        )

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-buy",
                    title: "Buy\u{2026}",
                    keyCap: "B",
                    tooltip: "Buy \(contractTitle) in the order window",
                    tooltipAlignment: .leading,
                    action: .buySymbol(symbol: und, optionContract: contract)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-sell",
                    title: "Sell\u{2026}",
                    keyCap: "S",
                    tooltip: "Sell \(contractTitle) in the order window",
                    tooltipAlignment: .center,
                    action: .sellSymbol(symbol: und, optionContract: contract)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-addstrategy",
                    title: "Add to Strategy",
                    keyCap: nil,
                    tooltip: "Add \(contractTitle) to the Strategy Builder",
                    tooltipAlignment: .center,
                    action: .addOptionToStrategy(contract: contract)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-chain",
                    title: "Open Chain",
                    keyCap: "O",
                    tooltip: "Open the \(und) option chain at \(expShort)",
                    tooltipAlignment: .center,
                    action: .openOptionChain(symbol: und, focusContract: contract)
                )
            ],
            moreItems: []
        )

        let head = context.makeHead(
            eyebrowBold: contractTitle,
            eyebrowMuted: companyName,
            answerValue: KeelFormat.decimal(optAsk, decimals: 2),
            answerTone: .plain,
            answerWord: "ask",
            pillText: contractCost.isFinite ? "\(KeelFormat.decimal(contractCost, decimals: 2)) a contract" : nil,
            pillTone: .accent,
            sentence: "Breakeven \(KeelFormat.decimal(breakeven, decimals: 2)) at expiry \u{00B7} \u{0394} \(KeelFormat.decimal(delta, decimals: 2)) \u{00B7} \(dte) \(dte == 1 ? "day" : "days") left",
            rightColumnMode: .quote,
            quotedSymbol: und
        )

        return PeekKindPayload(
            kind: .optionContract,
            accessibilityLabel: "Preview: \(contractTitle), option",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "options",
                title: contractTitle,
                kindLabel: "Option",
                openTooltip: "Open the \(und) chain at \(expShort) \(strikeDisplay) \(rightWord)"
            ),
            head: head,
            tabRow: tabRow,
            stage: stage,
            optionTimeLeftStrip: nil,
            overviewFacts: overviewFacts,
            severalTable: nil,
            bookTab: nil,
            newsItems: [],
            newsSourceCaption: nil,
            detailGroups: detailGroups,
            commandBar: cmdBar,
            footer: PeekFooterViewModel(
                isVisible: true,
                text: "1 contract bought at the ask (\(KeelFormat.decimal(optAsk, decimals: 2)), \(KeelFormat.decimal(contractCost, decimals: 2)) total) to \(expLabel).",
                iconName: "info"
            ),
            openReturnAction: .openOptionChain(symbol: und, focusContract: contract)
        )
    }

    // MARK: - Kind 8 (`QK8`): Notification (`PANEL.md` §3.2 row 8, `notification.js`, `R4` Unread Invariant)

    private static let smallTitleWords: Set<String> = [
        "a", "an", "and", "as", "at", "in", "of", "on", "or", "the", "to"
    ]

    private static func titleCaseCommandLabel(_ raw: String) -> String {
        raw
            .split(separator: " ")
            .enumerated()
            .map { idx, part in
                let word = String(part)
                if idx > 0 && smallTitleWords.contains(word.lowercased()) {
                    return word.lowercased()
                }
                guard let first = word.first else { return word }
                return String(first).uppercased() + word.dropFirst()
            }
            .joined(separator: " ")
    }

    private static func notificationPrimaryButtonTitle(for item: NotificationItem) -> String? {
        guard !item.destination.isEmpty,
              item.destination != "none",
              !item.actionLabel.isEmpty else {
            return nil
        }
        if item.destination == "chart", let sym = item.symbol {
            return "Show \(sym) Chart"
        }
        var titled = titleCaseCommandLabel(item.actionLabel)
        if item.destination.hasPrefix("ticket") && !titled.hasSuffix("\u{2026}") {
            titled += "\u{2026}"
        }
        return titled
    }

    private static func notificationSingularWord(_ kind: NotificationKind) -> String {
        switch kind {
        case .fill: return "Fill"
        case .order: return "Order"
        case .reject: return "Rejected"
        case .priceAlert: return "Price alert"
        case .optionRisk: return "Option risk"
        case .connection: return "Connection"
        case .system: return "Keel"
        }
    }

    private static func notificationFallbackShortAnswer(_ kind: NotificationKind) -> String {
        switch kind {
        case .order: return "Order placed"
        case .connection: return "Connection lost"
        case .system: return "Keel restart"
        case .optionRisk: return "Option risk"
        case .priceAlert: return "Price alert"
        case .fill: return "Fill"
        case .reject: return "Rejected"
        }
    }

    private static func notificationGlyph(_ kind: NotificationKind) -> (name: String, tone: PeekSemanticTone) {
        switch kind {
        case .fill: return ("check", .plain)
        case .order: return ("list", .plain)
        case .reject: return ("error", .warn)
        case .priceAlert: return ("bell", .plain)
        case .optionRisk: return ("warning", .warn)
        case .connection: return ("wifi-off", .warn)
        case .system: return ("refresh", .plain)
        }
    }

    private static func extractFirstDecimal(in text: String) -> Double? {
        var buffer = ""
        var seenDigit = false
        var seenDot = false
        for ch in text {
            if ch.isASCII && ch.isNumber {
                buffer.append(ch)
                seenDigit = true
            } else if ch == "," && seenDigit && !seenDot {
                continue
            } else if ch == "." && seenDigit && !seenDot {
                buffer.append(ch)
                seenDot = true
            } else if seenDigit {
                if seenDot {
                    return Double(buffer)
                }
                buffer = ""
                seenDigit = false
                seenDot = false
            }
        }
        return (seenDigit && seenDot) ? Double(buffer) : nil
    }

    private static func parseRejectedStopTitle(_ title: String) -> (side: String, quantity: Int, symbol: String, stopPrice: Double)? {
        // Matches e.g. "Order rejected · Sell 50 AAPL stop 220.00"
        let tokens = title.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard tokens.count >= 5 else { return nil }
        for idx in 0...(tokens.count - 5) {
            let side = tokens[idx]
            guard side.caseInsensitiveCompare("Buy") == .orderedSame
                    || side.caseInsensitiveCompare("Sell") == .orderedSame,
                  let qty = Int(tokens[idx + 1]),
                  tokens[idx + 3].caseInsensitiveCompare("stop") == .orderedSame else {
                continue
            }
            let sym = tokens[idx + 2].uppercased()
            let cleanedPx = tokens[idx + 4].replacingOccurrences(of: ",", with: "")
            if let stopPx = Double(cleanedPx), stopPx > 0 {
                let normalizedSide = side.prefix(1).uppercased() + side.dropFirst().lowercased()
                return (side: String(normalizedSide), quantity: qty, symbol: sym, stopPrice: stopPx)
            }
        }
        return nil
    }

    internal static func buildNotification(
        entry: StoredNotificationEntry,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        // INVARIANT R4: Pure read of `entry.item`; never mutates `isUnread` or `NotificationStore`.
        let n = entry.item
        func factValue(_ key: String) -> String {
            n.facts.first(where: { $0.label == key })?.value ?? ""
        }

        let ownSymbol = n.symbol.map(PeekBuildContext.normalized) ?? ""
        let hasOwnSymbol = !ownSymbol.isEmpty
        let chartSym = hasOwnSymbol ? ownSymbol : context.activeWorkspaceSymbol

        let q = context.quote(forSymbol: chartSym)
        let dp = PeekStageBuilder.priceDecimals(forPrice: q.last)
        let lastPx = q.last ?? .nan
        let companyName = context.instrument(chartSym)?.name ?? chartSym

        let nWall = EasternWallTime(date: n.timestamp)
        let nMinute = nWall.minuteOfDay
        let noticeMoment = PeekStageMoment(timestamp: n.timestamp)
        let nTradeDate = context.clock.schedule.tradeDate(at: n.timestamp)
        let isPast = (nTradeDate != context.clock.tradeDate)
        let isToday = nWall.calendarDate == context.clock.calendarDate
        let whenText = KeelFormat.timeOfDay(minute: nMinute)
        let dayWord = isToday ? "Today" : nWall.calendarDate.label

        let stockPos = hasOwnSymbol
            ? context.positions.first(where: { $0.contract.symbol == chartSym && $0.contract.kind != .option })
            : nil
        let workingOrdersOnSym = hasOwnSymbol
            ? context.openOrders.filter { $0.contract.symbol == chartSym && $0.status.isWorking }
            : []

        // What tells of an order is written from the order itself, in the user's language.
        let engine = EngineText(localizer: context.localizer, now: n.timestamp)
        let shownTitle = n.order == nil ? n.title : engine.title(of: n)
        let shownBody = n.order == nil ? n.body : engine.body(of: n)
        let headParts = shownTitle.components(separatedBy: " \u{00B7} ")
        let headFirst = headParts.first ?? shownTitle
        let needsActionNow = n.needsAction && !entry.isHandled
        let goButtonTitle = notificationPrimaryButtonTitle(for: n)
        let glyph = notificationGlyph(n.kind)

        let range = context.selectedRange
        let is1D = (range == .oneDay)
        let lastL2Prefix = hasOwnSymbol ? "" : "\(chartSym) \u{00B7} "
        let lastL2Time = (isPast && is1D)
            ? "today \(context.clock.formattedTime)"
            : "\(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
        let lastLevel = PeekStageLevelSpec(
            id: "last",
            price: lastPx,
            priceText: KeelFormat.decimal(lastPx, decimals: dp),
            tone: .last,
            label: "Last",
            line2: "\(lastL2Prefix)\(lastL2Time)"
        )

        let tabs: [PeekTabId] = [.overview, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: range))

        let noticeGroup = PeekDetailGroupViewModel(
            id: "g-notice",
            title: "Notification",
            rows: [
                PeekStageBuilder.textFact(id: "dn-kind", label: "Kind", value: notificationSingularWord(n.kind)),
                PeekStageBuilder.textFact(
                    id: "dn-state",
                    label: "State",
                    value: "\(n.isUnread ? "Unread" : "Read")\(needsActionNow ? " \u{00B7} needs action" : "")"
                )
            ]
        )

        let replayRelativeMinute = nWall.calendarDate.calendarDays(from: nTradeDate) * 1_440 + nMinute

        // Special rejected-stop visualization (`n1`, `notification.js` lines 38-78): ghost stop + vertical gap bracket (`qx-gap`)
        if n.kind == .reject, hasOwnSymbol, let rj = parseRejectedStopTitle(n.title) {
            let workingStops = workingOrdersOnSym.filter { $0.isProtectiveStopOrder }
            let otherWorking = workingOrdersOnSym.filter { !$0.isProtectiveStopOrder }
            let thenPx = extractFirstDecimal(in: factValue("Last price then"))
                ?? context.price(chartSym, at: n.timestamp)
                ?? .nan
            let said = factValue("IBKR said")
            let saidParts = said.components(separatedBy: " \u{00B7} ")
            let errorCode = saidParts.first ?? "Error 201"
            let rawWhy = saidParts.count > 1 ? saidParts.dropFirst().joined(separator: " \u{00B7} ") : shownBody
            let capitalizedWhy = rawWhy.prefix(1).uppercased() + rawWhy.dropFirst()
            let gapAmt = abs(rj.stopPrice - thenPx)
            let gapDirection = rj.stopPrice >= thenPx ? "above" : "below"

            let levels: [PeekStageLevelSpec] = [
                lastLevel,
                PeekStageLevelSpec(
                    id: "stop",
                    price: rj.stopPrice,
                    priceText: KeelFormat.decimal(rj.stopPrice, decimals: dp),
                    tone: rj.side == "Sell" ? .down : .up,
                    label: "\(rj.side) stop \u{00D7} \(KeelFormat.integer(rj.quantity))",
                    line2: "rejected \u{00B7} never live",
                    line3: "\(KeelFormat.decimal(gapAmt, decimals: dp)) \(gapDirection) the last then",
                    line3Tone: .warn,
                    span: PeekLevelTimeSpan(
                        from: noticeMoment,
                        to: noticeMoment
                    )
                )
            ]
            let markers: [PeekStageMarkerSpec] = [
                PeekStageMarkerSpec(
                    id: "mk-reject",
                    moment: noticeMoment,
                    price: thenPx,
                    tone: .warn,
                    label: "Rejected \(whenText)",
                    dayLabel: "Rejected \(isToday ? "today" : nWall.calendarDate.shortLabel)"
                )
            ]

            let rawSeries = (is1D && isPast)
                ? context.pastDaySeries(for: chartSym, on: nTradeDate)
                : context.series(for: chartSym, range: range)
            let initialStage = PeekStageBuilder.buildPriceStage(
                bars: rawSeries.bars,
                range: range,
                mode: rawSeries.mode,
                interval: rawSeries.interval,
                levels: levels,
                markers: markers,
                isPastTradeDate: (is1D && isPast),
                statusText: rawSeries.statusText,
                currentTradeDate: context.clock.tradeDate,
                decimals: dp
            )

            // Rejected-stop vertical gap bracket from marker to rejected stop line (`notification.js` lines 50-52)
            var bracketPaths: [PeekStageCustomPath] = []
            if let mk = initialStage.markers.first, let frame = initialStage.frame {
                let yStop = frame.y(forPrice: rj.stopPrice)
                let yMarkerTop = (rj.stopPrice >= thenPx) ? (mk.y - 9.0) : (mk.y + 9.0)
                if abs(yMarkerTop - yStop) > 10.0 {
                    let x = mk.x
                    let endY = (rj.stopPrice >= thenPx) ? (yStop + 1.0) : (yStop - 1.0)
                    let d = "M\(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(x))) \(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(yMarkerTop)))V\(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(endY)))M\(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(x - 4.0))) \(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(yStop)))H\(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(x + 4.0)))"
                    bracketPaths.append(PeekStageCustomPath(id: "reject-gap-bracket", path: d, style: .rejectedStopGapBracket))
                }
            }

            let stage = bracketPaths.isEmpty
                ? initialStage
                : PeekStageBuilder.buildPriceStage(
                    bars: rawSeries.bars,
                    range: range,
                    mode: rawSeries.mode,
                    interval: rawSeries.interval,
                    levels: levels,
                    markers: markers,
                    customPaths: bracketPaths,
                    isPastTradeDate: (is1D && isPast),
                    statusText: rawSeries.statusText,
                    currentTradeDate: context.clock.tradeDate,
                    decimals: dp
                )

            let orderChip = "\(rj.side) stop \(KeelFormat.decimal(rj.stopPrice, decimals: dp)) \u{00D7} \(KeelFormat.integer(rj.quantity))"
            let stopsText = workingStops.isEmpty
                ? "None"
                : workingStops.compactMap { PeekPositionKinds.primaryOrderPrice($0).map { KeelFormat.decimal($0, decimals: dp) } }.joined(separator: ", ")
            let workingTip = workingOrdersOnSym.isEmpty
                ? "No working orders on \(chartSym)"
                : "Working on \(chartSym): " + workingOrdersOnSym.map {
                    "\(PeekPositionKinds.orderTitle($0, decimals: dp)) \u{00D7} \(KeelFormat.quantity($0.remainingQuantity))"
                }.joined(separator: ", ")

            let overviewFacts = PeekStageBuilder.placeFactTooltips([
                PeekStageBuilder.textFact(
                    id: "f-said",
                    label: "IBKR said",
                    value: String(capitalizedWhy),
                    tone: .warn,
                    riseAndFall: context.riseAndFall,
                    note: errorCode,
                    tooltip: "\(dayWord) \(whenText) ET \u{00B7} IBKR \(errorCode.lowercased())",
                    isWide: true
                ),
                PeekStageBuilder.chipFact(
                    id: "f-ord",
                    label: "Order",
                    text: orderChip,
                    tone: .plain,
                    iconName: rj.side == "Sell" ? "arrow-down-right" : "arrow-up-right",
                    tooltip: "\(factValue("Order")) \u{00B7} never went live"
                ),
                PeekStageBuilder.textFact(id: "f-then", label: "Last price then", value: KeelFormat.decimal(thenPx, decimals: dp)),
                PeekStageBuilder.textFact(
                    id: "f-held",
                    label: "Held now",
                    value: stockPos.map { "\(KeelFormat.quantity($0.quantity)) shares" } ?? "None",
                    note: stockPos.map { "@ \(KeelFormat.decimal($0.averagePrice, decimals: dp))" }
                ),
                PeekStageBuilder.textFact(
                    id: "f-stop",
                    label: "Stop at IB",
                    value: stopsText,
                    tone: workingStops.isEmpty ? .warn : .plain,
                    riseAndFall: context.riseAndFall,
                    tooltip: workingTip
                )
            ])

            let detailGroups: [PeekDetailGroupViewModel] = [
                PeekDetailGroupViewModel(
                    id: "g-what",
                    title: "What happened",
                    trailingNote: "\(dayWord), \(whenText) ET",
                    rows: [PeekStageBuilder.sentenceFact(id: "dw-lead", text: n.lead.isEmpty ? shownBody : n.lead)]
                ),
                PeekDetailGroupViewModel(
                    id: "g-todo",
                    title: "What to do",
                    rows: [PeekStageBuilder.sentenceFact(id: "dt-todo", text: n.actionGuidance)]
                ),
                PeekDetailGroupViewModel(
                    id: "g-facts",
                    title: "Facts",
                    rows: n.facts.enumerated().map { idx, f in
                        PeekStageBuilder.textFact(id: "df-\(idx)", label: f.label, value: f.value, isWide: true)
                    }
                ),
                PeekDetailGroupViewModel(
                    id: "g-now",
                    title: "Now",
                    trailingNote: "at \(context.clock.formattedTime)",
                    rows: [
                        PeekStageBuilder.textFact(id: "dnow-last", label: "Last", value: KeelFormat.decimal(lastPx, decimals: dp)),
                        PeekStageBuilder.textFact(
                            id: "dnow-held",
                            label: "Held",
                            value: stockPos.map { "\(KeelFormat.quantity($0.quantity)) @ \(KeelFormat.decimal($0.averagePrice, decimals: dp))" } ?? "None"
                        ),
                        PeekStageBuilder.textFact(
                            id: "dnow-stop",
                            label: "The stop price \(KeelFormat.decimal(rj.stopPrice, decimals: dp)) against the last",
                            value: PeekStageBuilder.awayText(price: rj.stopPrice, from: lastPx),
                            isWide: true
                        ),
                        PeekStageBuilder.textFact(
                            id: "dnow-work",
                            label: "Working on \(chartSym)",
                            value: workingOrdersOnSym.isEmpty
                                ? "None"
                                : workingOrdersOnSym.map { "\(PeekPositionKinds.orderTitle($0, decimals: dp)) \u{00D7} \(KeelFormat.quantity($0.remainingQuantity))" }.joined(separator: ", "),
                            isWide: true
                        )
                    ]
                ),
                noticeGroup
            ]

            let primaryLabel = goButtonTitle ?? "Fix and Send Again\u{2026}"
            let cmdBar = context.makeCommandBar(
                buttons: [
                    PeekCommandButtonViewModel(
                        id: "cmd-primary",
                        title: primaryLabel,
                        keyCap: nil,
                        tooltip: n.destination == "orders" ? "Show it in Portfolio \u{203A} Orders" : "Open the order window with this stop, to change it and send it again",
                        tooltipAlignment: .leading,
                        action: .notificationPrimary(notificationId: n.id)
                    ),
                    PeekCommandButtonViewModel(
                        id: "cmd-read",
                        title: n.isUnread ? "Mark as Read" : "Mark as Unread",
                        keyCap: nil,
                        tooltip: n.isUnread ? "Previewing leaves it unread" : "Mark it unread again",
                        tooltipAlignment: .center,
                        action: .toggleNotificationRead(notificationId: n.id, markAsRead: n.isUnread)
                    )
                ],
                moreItems: [
                    PeekMoreMenuItemViewModel(
                        id: "more-replay",
                        title: "Replay This Moment",
                        action: .replayMoment(tradeDate: nTradeDate, relativeMinuteET: replayRelativeMinute, symbol: chartSym)
                    ),
                    PeekMoreMenuItemViewModel(
                        id: "more-handled",
                        title: "I\u{2019}ve Handled It",
                        action: .markNotificationHandled(notificationId: n.id)
                    ),
                    PeekMoreMenuItemViewModel(
                        id: "more-delete",
                        title: "Delete Notification",
                        action: .deleteNotification(notificationId: n.id)
                    )
                ]
            )

            let heldCountStr = stockPos.map { KeelFormat.quantity($0.quantity) } ?? "0"
            let otherClause = otherWorking.first.map {
                "; \(PeekPositionKinds.orderTitle($0, decimals: dp)) \u{00D7} \(KeelFormat.quantity($0.remainingQuantity)) is working."
            } ?? "."
            let footText = "Held \(heldCountStr) \(chartSym) with no stop at IB\(otherClause)"

            let head = context.makeHead(
                eyebrowBold: chartSym,
                eyebrowMuted: companyName,
                answerValue: headFirst,
                answerTone: .plain,
                answerWord: "",
                pillText: n.isUnread ? "Unread" : nil,
                pillTone: .accent,
                sentence: "\(headParts.dropFirst().joined(separator: " \u{00B7} ")) \u{00B7} \(whenText) \u{00B7} IBKR \(errorCode.lowercased())",
                rightColumnMode: .none,
                quotedSymbol: nil
            )

            return PeekKindPayload(
                kind: .notification,
                accessibilityLabel: "Preview: notification, \(shownTitle)",
                bodyHeight: PeekPanelMetrics.bodyHeight,
                usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
                titleBar: context.makeTitleBar(
                    glyphName: glyph.name,
                    glyphTone: glyph.tone,
                    title: headFirst,
                    kindLabel: "Notification",
                    openTooltip: "\(primaryLabel.replacingOccurrences(of: "\u{2026}", with: "")) in the order window"
                ),
                head: head,
                tabRow: tabRow,
                stage: stage,
                optionTimeLeftStrip: nil,
                overviewFacts: overviewFacts,
                severalTable: nil,
                bookTab: nil,
                newsItems: [],
                newsSourceCaption: nil,
                detailGroups: detailGroups,
                commandBar: cmdBar,
                footer: PeekFooterViewModel(isVisible: true, text: footText, iconName: "warning"),
                openReturnAction: .notificationPrimary(notificationId: n.id)
            )
        }

        // General notifications (`fill`, `order`, `priceAlert`, `optionRisk`, `connection`, `system`)
        let pxAtMoment = context.price(chartSym, at: n.timestamp) ?? .nan
        let extractedLevelPrice: Double? = {
            guard hasOwnSymbol else { return nil }
            switch n.kind {
            case .fill:
                if let atSplit = headFirst.components(separatedBy: "@").dropFirst().first {
                    return extractFirstDecimal(in: atSplit)
                }
                return nil
            case .order:
                return extractFirstDecimal(in: factValue("Order"))
            case .priceAlert:
                return extractFirstDecimal(in: factValue("Alert")) ?? extractFirstDecimal(in: n.title)
            case .optionRisk:
                // Parse option strike from "Position" fact e.g. "Short 2 · TSLA Dec 18 340 P"
                let posFact = factValue("Position")
                let parts = posFact.split(separator: " ").map(String.init)
                if parts.count >= 2,
                   let lastPart = parts.last,
                   (lastPart == "P" || lastPart == "C" || lastPart == "Put" || lastPart == "Call"),
                   let strikeVal = Double(parts[parts.count - 2].replacingOccurrences(of: ",", with: "")) {
                    return strikeVal
                }
                return nil
            case .reject, .connection, .system:
                return nil
            }
        }()

        let isSoldTitle = n.title.hasPrefix("Sold ")
        let markerAndLevelTone: PeekRailTone = {
            switch n.kind {
            case .fill: return isSoldTitle ? .down : .up
            case .order: return n.title.hasPrefix("Sell ") ? .down : .up
            case .optionRisk: return .plain
            default: return .warn
            }
        }()
        let markerSemanticTone: PeekSemanticTone = {
            switch markerAndLevelTone {
            case .up: return .up
            case .down: return .down
            case .warn: return .warn
            default: return .plain
            }
        }()
        let markerVerb: String = {
            switch n.kind {
            case .fill: return isSoldTitle ? "Sold" : "Bought"
            case .order: return "Placed"
            case .priceAlert: return "Triggered"
            case .optionRisk: return "Noticed"
            case .connection: return "Lost"
            case .system: return "Restart"
            case .reject: return "Rejected"
            }
        }()
        let levelLabel: String = {
            switch n.kind {
            case .fill: return "\(isSoldTitle ? "Sold" : "Bought") at"
            case .order: return "Order at"
            case .priceAlert: return "Alert at"
            case .optionRisk: return "Strike"
            case .reject: return "Rejected at"
            case .connection, .system: return "Price"
            }
        }()

        var levels: [PeekStageLevelSpec] = [lastLevel]
        if let lvPx = extractedLevelPrice {
            let span: PeekLevelTimeSpan? = (n.kind == .optionRisk)
                ? nil
                : PeekLevelTimeSpan(from: noticeMoment, to: nil)
            levels.append(
                PeekStageLevelSpec(
                    id: "note-lv",
                    price: lvPx,
                    priceText: KeelFormat.decimal(lvPx, decimals: dp),
                    tone: n.kind == .priceAlert ? .warn : markerAndLevelTone,
                    label: levelLabel,
                    line2: PeekStageBuilder.awayText(price: lvPx, from: lastPx),
                    iconName: n.kind == .priceAlert ? "bell" : nil,
                    span: span
                )
            )
        }

        let markerPx = (n.kind == .fill && extractedLevelPrice != nil) ? (extractedLevelPrice ?? pxAtMoment) : pxAtMoment
        let markers: [PeekStageMarkerSpec] = [
            PeekStageMarkerSpec(
                id: "mk-note",
                moment: noticeMoment,
                price: markerPx,
                tone: markerSemanticTone,
                label: "\(markerVerb) \(whenText)",
                dayLabel: "\(markerVerb) \(isToday ? "today" : nWall.calendarDate.shortLabel)"
            )
        ]

        let rawSeries = (is1D && isPast)
            ? context.pastDaySeries(for: chartSym, on: nTradeDate)
            : context.series(for: chartSym, range: range)
        let stage = PeekStageBuilder.buildPriceStage(
            bars: rawSeries.bars,
            range: range,
            mode: rawSeries.mode,
            interval: rawSeries.interval,
            levels: levels,
            markers: markers,
            isPastTradeDate: (is1D && isPast),
            statusText: rawSeries.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: dp
        )

        // Pack Overview facts into at most 3 rows (`R9`), widening orphaned single-column cells (`notification.js` lines 90-98)
        var candidates: [(key: String, value: String, tip: String?)] = n.facts.map { ($0.label, $0.value, nil) }
        if hasOwnSymbol {
            if n.kind != .optionRisk {
                let heldVal = stockPos.map { "\(KeelFormat.quantity($0.quantity)) @ \(KeelFormat.decimal($0.averagePrice, decimals: dp))" } ?? "None"
                candidates.append(("Held now", heldVal, nil))
            }
            candidates.append(("\(chartSym) then", KeelFormat.decimal(pxAtMoment, decimals: dp), "At \(whenText) ET, \(dayWord.lowercased())"))
        } else {
            candidates.append(("Time", "\(dayWord), \(whenText)", nil))
        }

        struct PackedFact {
            let key: String
            let value: String
            var isWide: Bool
            let tip: String?
        }
        var packed: [PackedFact] = []
        var col = 0
        var usedRows = 0
        for item in candidates {
            let wide = (item.key.count + item.value.count) > 30
            let nextRows = wide ? (col > 0 ? usedRows + 2 : usedRows + 1) : (col > 0 ? usedRows : usedRows + 1)
            if nextRows > 3 {
                continue
            }
            if wide {
                usedRows += (col > 0 ? 2 : 1)
                col = 0
            } else {
                if col == 0 {
                    usedRows += 1
                }
                col = (col > 0) ? 0 : 1
            }
            packed.append(PackedFact(key: item.key, value: item.value, isWide: wide, tip: item.tip))
        }
        var openHalfIdx: Int?
        for idx in packed.indices {
            if packed[idx].isWide {
                if let prev = openHalfIdx {
                    packed[prev].isWide = true
                }
                openHalfIdx = nil
            } else {
                openHalfIdx = (openHalfIdx != nil) ? nil : idx
            }
        }
        if let trailingHalf = openHalfIdx {
            packed[trailingHalf].isWide = true
        }

        let overviewFacts = PeekStageBuilder.placeFactTooltips(
            packed.enumerated().map { idx, item in
                PeekStageBuilder.textFact(
                    id: "fn-\(idx)",
                    label: item.key,
                    value: item.value,
                    tooltip: item.tip,
                    isWide: item.isWide
                )
            }
        )

        // Details groups
        var detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(
                id: "g-what",
                title: "What happened",
                trailingNote: "\(dayWord), \(whenText) ET",
                rows: [PeekStageBuilder.sentenceFact(id: "dw-lead", text: !n.lead.isEmpty ? n.lead : (!shownBody.isEmpty ? shownBody : shownTitle))]
            )
        ]
        if !n.actionGuidance.isEmpty {
            detailGroups.append(
                PeekDetailGroupViewModel(
                    id: "g-todo",
                    title: "What to do",
                    rows: [PeekStageBuilder.sentenceFact(id: "dt-todo", text: n.actionGuidance)]
                )
            )
        }
        detailGroups.append(
            PeekDetailGroupViewModel(
                id: "g-facts",
                title: "Facts",
                rows: n.facts.enumerated().map { idx, f in
                    PeekStageBuilder.textFact(id: "df-\(idx)", label: f.label, value: f.value, isWide: true)
                }
            )
        )
        if hasOwnSymbol {
            var nowRows: [PeekFactRowViewModel] = [
                PeekStageBuilder.textFact(id: "dnow-last", label: "Last", value: KeelFormat.decimal(lastPx, decimals: dp)),
                PeekStageBuilder.textFact(
                    id: "dnow-held",
                    label: "Held",
                    value: stockPos.map { "\(KeelFormat.quantity($0.quantity)) @ \(KeelFormat.decimal($0.averagePrice, decimals: dp))" } ?? "None"
                )
            ]
            if let lvPx = extractedLevelPrice {
                nowRows.append(
                    PeekStageBuilder.textFact(
                        id: "dnow-lv",
                        label: "The price \(KeelFormat.decimal(lvPx, decimals: dp)) against the last",
                        value: PeekStageBuilder.awayText(price: lvPx, from: lastPx),
                        isWide: true
                    )
                )
            }
            nowRows.append(
                PeekStageBuilder.textFact(
                    id: "dnow-work",
                    label: "Working on \(chartSym)",
                    value: workingOrdersOnSym.isEmpty
                        ? "None"
                        : workingOrdersOnSym.map { "\(PeekPositionKinds.orderTitle($0, decimals: dp)) \u{00D7} \(KeelFormat.quantity($0.remainingQuantity))" }.joined(separator: ", "),
                    isWide: true
                )
            )
            detailGroups.append(
                PeekDetailGroupViewModel(
                    id: "g-now",
                    title: "Now",
                    trailingNote: "at \(context.clock.formattedTime)",
                    rows: nowRows
                )
            )
        }
        detailGroups.append(noticeGroup)

        let pillText: String? = n.isUnread ? "Unread" : (needsActionNow ? "Needs action" : nil)
        let maxAnsChars = pillText.map { 32 - $0.count } ?? 32
        let fitsInAnswer = headFirst.count <= maxAnsChars
        let resolvedAnswer = fitsInAnswer ? headFirst : notificationFallbackShortAnswer(n.kind)

        let lostForSuffix: String = {
            guard !fitsInAnswer, n.kind == .connection,
                  let rangeFor = headFirst.range(of: "for ", options: .backwards) else {
                return ""
            }
            return "for " + headFirst[rangeFor.upperBound...]
        }()

        let sayPrefix: String
        if !fitsInAnswer {
            sayPrefix = "\(headFirst) \u{00B7} "
        } else if headParts.count > 1 {
            sayPrefix = "\(headParts.dropFirst().joined(separator: " \u{00B7} ")) \u{00B7} "
        } else {
            sayPrefix = ""
        }
        let timeClause = isToday ? whenText : "\(nWall.calendarDate.shortLabel) \(whenText)"
        let sayText = "\(sayPrefix)\(timeClause) \u{00B7} \(notificationSingularWord(n.kind))"

        var buttons: [PeekCommandButtonViewModel] = []
        if let goLabel = goButtonTitle {
            let tip: String
            switch n.destination {
            case "chart": tip = "Open \(chartSym) on Trade"
            case "filled": tip = "Show it in Portfolio \u{203A} Filled"
            case "orders": tip = "Show it in Portfolio \u{203A} Orders"
            case "chain": tip = "Open the \(chartSym) option chain"
            default: tip = goLabel
            }
            buttons.append(
                PeekCommandButtonViewModel(
                    id: "cmd-primary",
                    title: goLabel,
                    keyCap: nil,
                    tooltip: tip,
                    tooltipAlignment: .leading,
                    action: .notificationPrimary(notificationId: n.id)
                )
            )
        }
        buttons.append(
            PeekCommandButtonViewModel(
                id: "cmd-read",
                title: n.isUnread ? "Mark as Read" : "Mark as Unread",
                keyCap: nil,
                tooltip: n.isUnread ? "Previewing leaves it unread" : "Mark it unread again",
                tooltipAlignment: buttons.isEmpty ? .leading : .center,
                action: .toggleNotificationRead(notificationId: n.id, markAsRead: n.isUnread)
            )
        )

        var moreItems: [PeekMoreMenuItemViewModel] = [
            PeekMoreMenuItemViewModel(
                id: "more-replay",
                title: "Replay This Moment",
                action: .replayMoment(tradeDate: nTradeDate, relativeMinuteET: replayRelativeMinute, symbol: hasOwnSymbol ? chartSym : nil)
            )
        ]
        if needsActionNow {
            moreItems.append(
                PeekMoreMenuItemViewModel(
                    id: "more-handled",
                    title: "I\u{2019}ve Handled It",
                    action: .markNotificationHandled(notificationId: n.id)
                )
            )
        }
        moreItems.append(
            PeekMoreMenuItemViewModel(
                id: "more-delete",
                title: "Delete Notification",
                action: .deleteNotification(notificationId: n.id)
            )
        )

        let eyebrowBold = hasOwnSymbol ? chartSym : ((n.kind == .connection || n.kind == .system) ? "IB Gateway" : "Keel")
        let eyebrowMuted = hasOwnSymbol ? companyName : "no symbol \u{00B7} \(chartSym)\u{2019}s chart shows the time"

        let footText: String
        let footIcon: String
        if needsActionNow {
            footText = "This needs your action."
            footIcon = "warning"
        } else if n.kind == .connection || n.kind == .system {
            footText = "Keel noted this; nothing was sent."
            footIcon = "info"
        } else {
            footText = "Previewing leaves it \(n.isUnread ? "unread." : "as it is.")"
            footIcon = "info"
        }

        let head = context.makeHead(
            eyebrowBold: eyebrowBold,
            eyebrowMuted: eyebrowMuted,
            answerValue: resolvedAnswer,
            answerTone: .plain,
            answerWord: lostForSuffix,
            pillText: pillText,
            pillTone: needsActionNow ? .warn : .accent,
            sentence: sayText,
            rightColumnMode: .none,
            quotedSymbol: nil
        )

        return PeekKindPayload(
            kind: .notification,
            accessibilityLabel: "Preview: notification, \(shownTitle)",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: glyph.name,
                glyphTone: glyph.tone,
                title: fitsInAnswer ? headFirst : resolvedAnswer,
                kindLabel: "Notification",
                openTooltip: goButtonTitle?.replacingOccurrences(of: "\u{2026}", with: "") ?? "Close the preview"
            ),
            head: head,
            tabRow: tabRow,
            stage: stage,
            optionTimeLeftStrip: nil,
            overviewFacts: overviewFacts,
            severalTable: nil,
            bookTab: nil,
            newsItems: [],
            newsSourceCaption: nil,
            detailGroups: detailGroups,
            commandBar: context.makeCommandBar(buttons: buttons, moreItems: moreItems),
            footer: PeekFooterViewModel(isVisible: true, text: footText, iconName: footIcon),
            openReturnAction: .notificationPrimary(notificationId: n.id)
        )
    }

    // MARK: - Kind 10 (`QK10`): Read-Only US Market Index (`PANEL.md` §3.2 row 10, `index.js`)

    /// The index shown beside another one: the market's volatility, and for that the market itself.
    internal static func companionIndex(of symbol: String) -> String {
        symbol == "VIX" ? "SPX" : "VIX"
    }

    internal static func buildIndex(
        symbol rawSymbol: String,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let sym = (try? Contract.normalizeUSSymbol(rawSymbol)) ?? rawSymbol.uppercased()
        let inst = context.instrument(sym)
        let q = context.quote(forSymbol: sym)
        let dp = PeekStageBuilder.priceDecimals(forPrice: q.last)
        let lastPx = q.last ?? .nan
        let prevClose = q.previousClose ?? .nan
        let chg = q.change ?? (lastPx - prevClose)
        let chgPct = q.changePercent ?? (prevClose > 0 ? ((lastPx - prevClose) / prevClose) * 100.0 : .nan)
        let openPx = q.open ?? .nan
        let indexName = inst?.name ?? sym
        let proxySymbol = inst?.proxyETFSymbol
        let isInverse = Contract.risesWithFear(sym)

        // Stage levels: `Last` and `"Prev. close"` (shortened to fit 22-char rail line-1 budget with 4-digit index prices, `PANEL.md` §3.2 row 10)
        let levels: [PeekStageLevelSpec] = [
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.decimal(lastPx, decimals: dp),
                tone: .last,
                label: "Last",
                line2: "\(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
            ),
            PeekStageLevelSpec(
                id: "prev",
                price: prevClose,
                priceText: KeelFormat.decimal(prevClose, decimals: dp),
                tone: .plain,
                label: "Prev. close",
                line2: PeekStageBuilder.awayText(price: prevClose, from: lastPx)
            )
        ]

        let range = context.selectedRange
        let series = context.series(for: sym, range: range)
        let stage = PeekStageBuilder.buildPriceStage(
            bars: series.bars,
            range: range,
            mode: series.mode,
            interval: series.interval,
            levels: levels,
            statusText: series.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: dp
        )

        // Regular session progress meter (`9:30 AM` = `570` to `4:00 PM` = `960`)
        let regStart = 570
        let regEnd = context.clock.closeMinuteET(on: context.clock.tradeDate)
        let nowMin = context.clock.calendarMinuteET
        let inRegular = context.clock.calendarDate == context.clock.tradeDate && context.clock.schedule.isTradingDay(context.clock.tradeDate) && nowMin >= regStart && nowMin < regEnd
        let leftMin = max(0, regEnd - nowMin)
        let donePct = inRegular ? (Double(nowMin - regStart) / Double(max(1, regEnd - regStart))) * 100.0 : 0.0
        let leftFormatted = "\(leftMin / 60)h \(String(format: "%02d", leftMin % 60))m left"

        let gap = openPx - prevClose
        let zeroThreshold = pow(10.0, Double(-dp)) / 2.0
        let gapFact: PeekFactRowViewModel
        if abs(gap) < zeroThreshold {
            gapFact = PeekStageBuilder.textFact(
                id: "f-gap",
                label: "Gap at the open",
                value: KeelFormat.decimal(0.0, decimals: dp),
                tooltip: "Open against the previous close \(KeelFormat.decimal(prevClose, decimals: dp))"
            )
        } else {
            gapFact = PeekStageBuilder.signedFact(
                id: "f-gap",
                label: "Gap at the open",
                value: gap,
                decimals: dp,
                riseAndFall: context.riseAndFall,
                tooltip: "Open against the previous close \(KeelFormat.decimal(prevClose, decimals: dp))"
            )
        }

        let yearRange = context.week52Range(sym, quote: q)
        let w52 = (high: yearRange?.high ?? .nan, low: yearRange?.low ?? .nan)

        let fifthFact: PeekFactRowViewModel
        if let proxy = proxySymbol {
            let pq = context.quote(forSymbol: proxy)
            let pDp = PeekStageBuilder.priceDecimals(forPrice: pq.last)
            let pChg = pq.change ?? .nan
            let proxyName = context.instrument(proxy)?.name ?? proxy
            fifthFact = PeekStageBuilder.textFact(
                id: "f-proxy",
                label: proxy,
                value: PeekStageBuilder.priceAndChange(pq, decimals: pDp),
                tone: PeekSemanticTone.directional(pChg),
                riseAndFall: context.riseAndFall,
                tooltip: "\(proxyName), the ETF Keel trades for this index"
            )
        } else {
            fifthFact = PeekStageBuilder.textFact(
                id: "f-prev",
                label: "Previous close",
                value: KeelFormat.decimal(prevClose, decimals: dp)
            )
        }

        let companionSymbol = companionIndex(of: sym)
        let companionName = context.instrument(companionSymbol)?.name ?? companionSymbol
        let cq = context.quote(forSymbol: companionSymbol)
        let cDp = PeekStageBuilder.priceDecimals(forPrice: cq.last)
        let cChg = cq.change ?? .nan
        let companionFact = PeekStageBuilder.textFact(
            id: "f-companion",
            label: companionSymbol,
            value: PeekStageBuilder.priceAndChange(cq, decimals: cDp),
            tone: PeekSemanticTone.directional(cChg, inverse: Contract.risesWithFear(companionSymbol)),
            riseAndFall: context.riseAndFall,
            tooltip: "\(companionName) \u{00B7} previous close \(KeelFormat.decimal(cq.previousClose, decimals: cDp))"
        )

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            PeekStageBuilder.textFact(id: "f-open", label: "Open", value: KeelFormat.decimal(openPx, decimals: dp)),
            gapFact,
            PeekStageBuilder.meterFact(
                id: "f-reg",
                label: "Regular session",
                valueText: inRegular ? leftFormatted : "Closed",
                percent: donePct,
                tooltip: "An index is calculated 9:30 AM to \(KeelFormat.timeOfDay(minute: regEnd)) ET only"
            ),
            PeekStageBuilder.rangeFact(
                id: "f-52",
                label: "52 weeks",
                low: w52.low,
                high: w52.high,
                at: lastPx,
                decimals: dp,
                tooltip: "52-week low and high; the dot is the last"
            ),
            fifthFact,
            companionFact
        ])

        // Overview only, range control alone (`PANEL.md` §3.2 row 10)
        let tabRow = context.makeTabRow(tabs: [], chartTabs: [.overview], rangeMode: .chartRange(selected: range))
        let targetSym = proxySymbol ?? sym
        let wordTone = PeekSemanticTone.directional(chg, inverse: isInverse)
        let pillTone = PeekSemanticTone.directional(chgPct, inverse: isInverse)

        let head = context.makeHead(
            eyebrowBold: sym,
            eyebrowMuted: indexName,
            answerValue: KeelFormat.decimal(lastPx, decimals: dp),
            answerTone: .plain,
            answerWord: PeekStageBuilder.changeText(chg, decimals: dp),
            answerWordTone: wordTone,
            pillText: chgPct.isFinite ? KeelFormat.percent(chgPct, decimals: 2) : nil,
            pillTone: pillTone,
            sentence: proxySymbol.map { "View only \u{00B7} \($0) follows this index" } ?? "View only \u{00B7} no ETF in Keel follows it",
            rightColumnMode: .side,
            quotedSymbol: sym
        )

        let openAction = PeekCommandAction.openSymbolOnTrade(symbol: targetSym)
        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-open-\(targetSym.lowercased())",
                    title: "Open \(targetSym)",
                    keyCap: nil,
                    tooltip: proxySymbol != nil ? "Open \(targetSym) on Trade" : "Open the \(sym) chart on Trade, view only",
                    tooltipAlignment: .leading,
                    action: openAction
                )
            ],
            moreItems: []
        )

        let footText = proxySymbol.map {
            "An index cannot be traded. Trade \($0) or its options."
        } ?? "An index cannot be traded."

        return PeekKindPayload(
            kind: .index,
            accessibilityLabel: "Preview: \(sym), index, view only",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: false,
            titleBar: context.makeTitleBar(
                glyphName: "chart-line",
                title: sym,
                kindLabel: "Index",
                openTooltip: "Open \(targetSym) on Trade"
            ),
            head: head,
            tabRow: tabRow,
            stage: stage,
            optionTimeLeftStrip: nil,
            overviewFacts: overviewFacts,
            severalTable: nil,
            bookTab: nil,
            newsItems: [],
            newsSourceCaption: nil,
            detailGroups: [],
            commandBar: cmdBar,
            footer: PeekFooterViewModel(isVisible: true, text: footText, iconName: "info"),
            openReturnAction: openAction
        )
    }
}
