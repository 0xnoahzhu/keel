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
        let dp = PeekStageBuilder.priceDecimals(forPrice: q.shownPrice)
        // What has not arrived is not a number: every text made of it is `—`. Without a trade today the close stands, without a change.
        let lastPx = q.shownPrice ?? .nan
        let prevClose = q.previousClose ?? .nan
        let chg = q.change ?? .nan
        let chgPct = q.changePercent ?? .nan
        let isOnlyClose = q.closeWithoutTrade != nil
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
        // The day of a candle that reaches IBKR's figure, or all but a hundredth of it: another peak would have another day (A111).
        func isThat(_ price: Double, of figure: Double) -> Bool { abs(price - figure) <= figure * 0.01 }
        let hi52DateText = hi52Bar.flatMap { isThat($0.high, of: w52.high) ? $0 : nil }.map {
            formatHistoricalDayLabel(PeekStageBuilder.calendarDate(of: $0), referenceYear: refYear)
        }
        let lo52DateText = lo52Bar.flatMap { isThat($0.low, of: w52.low) ? $0 : nil }.map {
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
                    priceText: KeelFormat.price(w52.high),
                    tone: .plain,
                    label: "52-week high",
                    line2: "\(PeekStageBuilder.awayText(price: w52.high, from: lastPx))\(setSuffix)"
                )
            )
        }
        if !isOnlyClose { levels.append(
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.price(lastPx),
                tone: .last,
                label: "Last",
                line2: context.timeOfLast(q)
            )
        ) }
        levels.append(
            PeekStageLevelSpec(
                id: "prev",
                price: prevClose,
                priceText: KeelFormat.price(prevClose),
                tone: .plain,
                label: "Previous close",
                line2: isOnlyClose ? "no trade today yet" : "change counts from here"
            )
        )
        for al in priceAlerts {
            levels.append(
                PeekStageLevelSpec(
                    id: "alert-\(al.rule.id)",
                    price: al.price,
                    priceText: KeelFormat.price(al.price),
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
            decimals: dp,
            clock: context.clock.shownClock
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
                value: KeelFormat.price(openPx),
                note: "\(KeelFormat.percent(openGapPct, decimals: 2)) gap"
            ),
            PeekStageBuilder.textFact(
                id: "f-vwap",
                label: "VWAP",
                value: KeelFormat.price(vwapPx),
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

        let regSessionVol = context.regularSessionVolume(sym)
        let exchangeName = inst?.primaryExchange.map(PeekStageBuilder.displayExchangeName) ?? KeelFormat.emDash
        let divText = PeekStageBuilder.dividendText(inst, context.phrases)
        let alertSummaryText: String
        if let firstAlert = priceAlerts.first {
            let extra = priceAlerts.count > 1 ? " +\(priceAlerts.count - 1)" : ""
            alertSummaryText = "Alert \(firstAlert.operatorWord) \(KeelFormat.price(firstAlert.price))\(extra)"
        } else {
            alertSummaryText = "None"
        }

        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(
                id: "g-quote",
                title: "Quote",
                trailingNote: context.timeOfLast(q),
                rows: [
                    PeekStageBuilder.textFact(id: "dq-ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.price(q.bid)) \u{00D7} \(KeelFormat.price(q.ask))"),
                    PeekStageBuilder.textFact(id: "dq-sz", label: "Sizes", value: "\(KeelFormat.integer(q.bidSize)) \u{00D7} \(KeelFormat.integer(q.askSize))"),
                    PeekStageBuilder.textFact(id: "dq-prev", label: "Previous close", value: KeelFormat.price(prevClose)),
                    PeekStageBuilder.textFact(id: "dq-open", label: "Open", value: KeelFormat.price(openPx)),
                    PeekStageBuilder.textFact(id: "dq-reg", label: "Regular range", value: "\(KeelFormat.price(regLow)) \u{2013} \(KeelFormat.price(regHigh))"),
                    PeekStageBuilder.textFact(id: "dq-night", label: "Since 8:00 PM", value: PeekStageBuilder.rangeSinceEvening(of: sym, context: context)),
                    PeekStageBuilder.textFact(id: "dq-vwap", label: "VWAP", value: KeelFormat.price(vwapPx)),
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
                    PeekStageBuilder.textFact(id: "dy-hi", label: "52-week high", value: KeelFormat.price(w52.high), note: hi52DateText),
                    PeekStageBuilder.textFact(id: "dy-lo", label: "52-week low", value: KeelFormat.price(w52.low), note: lo52DateText),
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
                    // Joined as English is: the names are put into words one by one, and joined with the mark of the language there.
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
            answerValue: KeelFormat.price(lastPx),
            answerTone: .plain,
            answerWord: context.localizer.closeInPlaceOfChange(q) ?? PeekStageBuilder.changeText(chg, decimals: dp),
            answerWordTone: chgTone,
            pillText: chgPct.isFinite ? KeelFormat.percent(chgPct, decimals: 2) : nil,
            pillTone: PeekSemanticTone.directional(chgPct),
            sentence: "\(heldClause)\(listsClause)",
            rightColumnMode: .side,
            quotedSymbol: sym,
            isMutedAName: true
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
        let dte = OptionExpiryTime.daysLeft(until: expiryTD, at: context.clock.timestamp)
        let expShort = expiryTD.shortLabel
        let expLabel = expiryTD.label

        let q = context.quote(forSymbol: und)
        let spot = q.last ?? .nan
        let companyName = context.instrument(und)?.name ?? und

        let chainReading = context.market.chain(und, expiry: expiryCode)
        // The contract's own line is there before the chain, which fills in what that one lacks (`A93`).
        let listed = chainReading.value?.chain.quote(of: contract)
        let chainQuote = context.market.optionQuote(contract).value.map {
            MarketHub.mergingQuote($0, into: listed ?? OptionChainQuote(bid: nil, ask: nil), asOf: context.clock.timestamp)
        } ?? listed
        let isAdjusted = contract.isAdjustedOption || listed?.isAdjustedNonStandard == true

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
            : KeelFormat.price(strike)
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
        let moment = context.clock.isLive ? context.present.now : nil
        let summary = leg.map {
            StrategyCalculator.evaluate(legs: [$0], spot: spot, iv: optIV ?? 0.0, dte: Double(dte), currentMinuteET: minuteNow, now: moment)
        }
        let breakeven = isAdjusted ? .nan : summary?.breakevens.first ?? (isCall ? (strike + optAsk) : (strike - optAsk))
        let maxLoss = summary?.maxLoss ?? (-contractCost)

        let pictureMode = context.contractPictureMode
        let stage: PeekStageViewModel
        if pictureMode == .payoff, leg == nil {
            let status: String
            if let error = chainReading.error ?? context.market.refusal(und) {
                status = context.localizer.refusalSentence(error, now: context.present.now, areServersAway: context.areServersAway)
            } else if !context.clock.isLive {
                status = context.localizer.string("peek.chart.payoffLiveOnly")
            } else if isAdjusted {
                status = context.localizer.string("peek.chart.payoffAdjusted")
            } else if chainReading.isReady, listed == nil {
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
                sampleCount: 80,
                now: moment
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
                    label: "Breakeven \(KeelFormat.price(breakeven))"
                ),
                PeekStageVerticalLineSpec(
                    id: "vl-today",
                    x: pf.x(forPrice: spot),
                    tone: .last,
                    label: "Today \(KeelFormat.price(spot))"
                )
            ]
            let levels: [PeekStageLevelSpec] = [
                PeekStageLevelSpec(
                    id: "zero",
                    price: 0.0,
                    priceText: "0.00",
                    tone: .plain,
                    label: "Zero",
                    line2: isCall ? "above it the call gains" : "above it the put gains"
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
                    priceText: KeelFormat.price(spot),
                    tone: .last,
                    label: "Last",
                    line2: "\(und) \u{00B7} \(context.timeOfLast(q))"
                ),
                PeekStageLevelSpec(
                    id: "strike",
                    price: strike,
                    priceText: KeelFormat.price(strike),
                    tone: .plain,
                    label: "Strike",
                    line2: PeekStageBuilder.awayText(price: strike, from: spot)
                ),
                PeekStageLevelSpec(
                    id: "be",
                    price: breakeven,
                    priceText: KeelFormat.price(breakeven),
                    tone: .avg,
                    label: "Breakeven",
                    line2: PeekStageBuilder.awayText(price: breakeven, from: spot)
                )
            ].filter { !isAdjusted || $0.id != "be" }
            stage = PeekStageBuilder.buildPriceStage(
                bars: series.bars,
                range: .oneDay,
                mode: series.mode,
                interval: series.interval,
                levels: levels,
                statusText: series.statusText,
                currentTradeDate: context.clock.tradeDate,
                decimals: 2,
                clock: context.clock.shownClock
            )
        }

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            PeekStageBuilder.textFact(
                id: "f-ba",
                label: "Bid \u{00D7} ask",
                value: "\(KeelFormat.price(optBid, isOption: true)) \u{00D7} \(KeelFormat.price(optAsk, isOption: true))"
            ),
            PeekStageBuilder.textFact(id: "f-last", label: "Last", value: KeelFormat.price(optLast, isOption: true)),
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
                value: KeelFormat.price(breakeven),
                note: isAdjusted ? context.localizer.format("peek.adjusted", KeelFormat.integer(mult)) : "\(dte) \(dte == 1 ? "day" : "days") left"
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
                    PeekStageBuilder.textFact(id: "dc-ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.price(optBid, isOption: true)) \u{00D7} \(KeelFormat.price(optAsk, isOption: true))"),
                    PeekStageBuilder.textFact(id: "dc-mid", label: "Mid", value: KeelFormat.price(optMid, isOption: true)),
                    PeekStageBuilder.textFact(id: "dc-last", label: "Last", value: KeelFormat.price(optLast, isOption: true)),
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
                    PeekStageBuilder.textFact(id: "de-k", label: "Strike", value: KeelFormat.price(strike)),
                    PeekStageBuilder.textFact(id: "de-be", label: "Breakeven", value: KeelFormat.price(breakeven)),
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
                    tooltip: isAdjusted
                        ? context.localizer.string("options.adjusted.notInStrategy") : "Add \(contractTitle) to the Strategy Builder",
                    tooltipAlignment: .center,
                    action: .addOptionToStrategy(contract: contract),
                    isEnabled: !isAdjusted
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
            eyebrowMuted: isAdjusted ? context.localizer.format("peek.adjusted.head", KeelFormat.integer(mult)) : companyName,
            answerValue: KeelFormat.price(optAsk, isOption: true),
            answerTone: .plain,
            answerWord: "ask",
            pillText: contractCost.isFinite ? "\(KeelFormat.decimal(contractCost, decimals: 2)) a contract" : nil,
            pillTone: .accent,
            sentence: "\(isAdjusted ? "" : "Breakeven \(KeelFormat.price(breakeven)) at expiry \u{00B7} ")\u{0394} \(KeelFormat.decimal(delta, decimals: 2)) \u{00B7} \(dte) \(dte == 1 ? "day" : "days") left",
            rightColumnMode: .quote,
            quotedSymbol: und,
            isMutedAName: true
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
                text: "1 contract bought at the ask (\(KeelFormat.price(optAsk, isOption: true)), \(KeelFormat.decimal(contractCost, decimals: 2)) total) to \(expLabel).",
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
        text.firstMatch(of: /[0-9][0-9,]*\.[0-9]+/).flatMap { Double($0.output.replacingOccurrences(of: ",", with: "")) }
    }

    /// The price in `11:32:08 AM ET at 183.04`. What an alert says in percent, dollars or contracts is no price of the stock (A111).
    static func soundedPrice(in fact: String) -> Double? {
        fact.firstMatch(of: /\ at ([0-9][0-9,]*\.[0-9]+)$/).flatMap { Double($0.output.1.replacingOccurrences(of: ",", with: "")) }
    }

    internal static func buildNotification(
        entry: StoredNotificationEntry,
        item n: NotificationItem,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        // INVARIANT R4: Pure read of the entry; never mutates `isUnread` or `NotificationStore`.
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
        // Every text of this preview is written here in the user's language, from what the bell and the page have; nothing is read again.
        let wording = PeekWording(localizer: context.localizer, now: context.clock.timestamp)
        let w = wording.text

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
            ? context.openOrders.filter { $0.contract.symbol == chartSym && $0.isOnShares && $0.status.isWorking }
            : []

        // A list that has not come after the connection is not an empty one (A114).
        let noPosition = context.arePositionsKnown ? "None" : KeelFormat.emDash
        let noOrder = context.ordersNotKnownText == nil ? "None" : KeelFormat.emDash

        let engine = EngineText(localizer: context.localizer, now: context.clock.timestamp)
        let told = PeekNoticeWords(n, engine: engine)
        let shownTitle = told.title
        let shownBody = told.body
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
            : context.timeOfLast(q)
        let lastLevel = PeekStageLevelSpec(
            id: "last",
            price: lastPx,
            priceText: KeelFormat.price(lastPx),
            tone: .last,
            label: "Last",
            line2: "\(lastL2Prefix)\(lastL2Time)"
        )

        let tabs: [PeekTabId] = [.overview, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: range))

        /// A row whose value is written already; label and note are Keel's.
        func written(_ row: PeekFactRowViewModel) -> PeekFactRowViewModel {
            var row = row
            row.isValueWorded = true
            return row
        }
        /// The words on the mark are there already when the chart is laid out; everything else on it is Keel's English.
        func worded(_ stage: PeekStageViewModel) -> PeekStageViewModel {
            var shown = wording.stage(stage)
            shown.markers = zip(shown.markers, stage.markers).map { marker, original in
                var marker = marker
                marker.label = original.label
                return marker
            }
            return shown
        }
        /// The working orders one after the other, each in the user's words: joined first, only the last of them would be translated.
        let wordedOrders = context.localizer.list(workingOrdersOnSym.map {
            w("\(PeekPositionKinds.orderTitle($0)) \u{00D7} \(KeelFormat.quantity($0.remainingQuantity))")
        })
        func mark(_ when: String) -> String { context.localizer.format(told.markKey, when) }
        let markDay = isToday ? w("today") : engine.dayNames.date(nWall.calendarDate)
        // What stands in the notice, as the page has it.
        let factsGroup = PeekDetailGroupViewModel(
            id: "g-facts",
            title: "Facts",
            rows: told.facts.enumerated().map { idx, f in
                written(PeekStageBuilder.textFact(id: "df-\(idx)", label: f.label, value: f.value, isWide: true))
            }
        )
        func sentence(_ id: String, _ text: String) -> PeekFactRowViewModel { written(PeekStageBuilder.sentenceFact(id: id, text: text)) }

        let noticeGroup = PeekDetailGroupViewModel(
            id: "g-notice",
            title: "Notification",
            rows: [
                PeekStageBuilder.textFact(id: "dn-kind", label: "Kind", value: notificationSingularWord(n.kind)),
                written(PeekStageBuilder.textFact(
                    id: "dn-state",
                    label: "State",
                    value: context.localizer.string(n.isUnread ? "peek.fact.n.unread" : "peek.fact.n.read")
                        + (needsActionNow ? " \u{00B7} \(w("needs action"))" : "")
                ))
            ]
        )

        let replayRelativeMinute = nWall.calendarDate.calendarDays(from: nTradeDate) * 1_440 + nMinute

        // Special rejected-stop visualization (`n1`, `notification.js` lines 38-78): ghost stop + vertical gap bracket (`qx-gap`)
        if hasOwnSymbol, let rj = n.refusedStop {
            let workingStops = workingOrdersOnSym.filter { $0.isProtectiveStopOrder }
            let otherWorking = workingOrdersOnSym.filter { !$0.isProtectiveStopOrder }
            let thenPx = extractFirstDecimal(in: factValue("Last price then"))
                ?? context.price(chartSym, at: n.timestamp)
                ?? .nan
            let refusal = n.refusal(in: engine)
            let errorCode = refusal.code
            let rawWhy = refusal.words
            let capitalizedWhy = rawWhy.prefix(1).uppercased() + rawWhy.dropFirst()
            let gapAmt = abs(rj.stopPrice - thenPx)
            let gapDirection = rj.stopPrice >= thenPx ? "above" : "below"

            let levels: [PeekStageLevelSpec] = [
                lastLevel,
                PeekStageLevelSpec(
                    id: "stop",
                    price: rj.stopPrice,
                    priceText: KeelFormat.price(rj.stopPrice),
                    tone: rj.side == "Sell" ? .down : .up,
                    label: "\(rj.side) stop \u{00D7} \(KeelFormat.integer(rj.quantity))",
                    line2: "rejected \u{00B7} never live",
                    line3: "\(KeelFormat.priceDistance(gapAmt, near: thenPx)) \(gapDirection) the last then",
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
                    label: mark(whenText),
                    dayLabel: mark(markDay)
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
                decimals: dp,
                clock: context.clock.shownClock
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
                    decimals: dp,
                    clock: context.clock.shownClock
                )

            let orderChip = "\(rj.side) stop \(KeelFormat.price(rj.stopPrice)) \u{00D7} \(KeelFormat.integer(rj.quantity))"
            let stopsText = workingStops.isEmpty
                ? noOrder
                : workingStops.compactMap { PeekPositionKinds.primaryOrderPrice($0).map { KeelFormat.price($0) } }.joined(separator: ", ")
            let workingTip = workingOrdersOnSym.isEmpty
                ? context.ordersNotKnownText ?? "No working orders on \(chartSym)"
                : "Working on \(chartSym): " + wordedOrders

            let overviewFacts = PeekStageBuilder.placeFactTooltips([
                written(PeekStageBuilder.textFact(
                    id: "f-said",
                    label: "IBKR said",
                    value: String(capitalizedWhy),
                    tone: .warn,
                    riseAndFall: context.riseAndFall,
                    note: errorCode.map(w),
                    tooltip: "\(dayWord) \(whenText) ET" + (errorCode.map { " \u{00B7} IBKR \($0.lowercased())" } ?? ""),
                    isWide: true
                )),
                PeekStageBuilder.chipFact(
                    id: "f-ord",
                    label: "Order",
                    text: orderChip,
                    tone: .plain,
                    iconName: rj.side == "Sell" ? "arrow-down-right" : "arrow-up-right",
                    tooltip: [factValue("Order"), "never went live"].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
                ),
                PeekStageBuilder.textFact(id: "f-then", label: "Last price then", value: KeelFormat.price(thenPx)),
                PeekStageBuilder.textFact(
                    id: "f-held",
                    label: "Held now",
                    value: stockPos.map { "\(KeelFormat.quantity($0.quantity)) shares" } ?? noPosition,
                    note: stockPos.map { "@ \(KeelFormat.price($0.averagePrice))" }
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
                    rows: [sentence("dw-lead", told.lead.isEmpty ? shownBody : told.lead)]
                ),
                PeekDetailGroupViewModel(id: "g-todo", title: "What to do", rows: [sentence("dt-todo", told.guidance)]),
                factsGroup,
                PeekDetailGroupViewModel(
                    id: "g-now",
                    title: "Now",
                    trailingNote: "at \(context.clock.formattedTime)",
                    rows: [
                        PeekStageBuilder.textFact(id: "dnow-last", label: "Last", value: KeelFormat.price(lastPx)),
                        PeekStageBuilder.textFact(
                            id: "dnow-held",
                            label: "Held",
                            value: stockPos.map { "\(KeelFormat.quantity($0.quantity)) @ \(KeelFormat.price($0.averagePrice))" } ?? noPosition
                        ),
                        PeekStageBuilder.textFact(
                            id: "dnow-stop",
                            label: "The stop price \(KeelFormat.price(rj.stopPrice)) against the last",
                            value: PeekStageBuilder.awayText(price: rj.stopPrice, from: lastPx),
                            isWide: true
                        ),
                        PeekStageBuilder.textFact(
                            id: "dnow-work",
                            label: "Working on \(chartSym)",
                            value: workingOrdersOnSym.isEmpty
                                ? noOrder
                                : wordedOrders,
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

            let heldCountStr = stockPos.map { KeelFormat.quantity($0.quantity) } ?? (context.arePositionsKnown ? "0" : KeelFormat.emDash)
            let otherClause = otherWorking.first.map {
                "; \(PeekPositionKinds.orderTitle($0)) \u{00D7} \(KeelFormat.quantity($0.remainingQuantity)) is working."
            } ?? "."
            // Another stop may work: then the position has one, whatever became of this order.
            let footText = context.ordersNotKnownText ?? (workingStops.isEmpty
                ? "Held \(heldCountStr) \(chartSym) with no stop at IB\(otherClause)"
                : context.localizer.format("peek.notice.stopStands", heldCountStr, chartSym, stopsText))
            let said = headParts.dropFirst() + [w(whenText)] + (errorCode.map { [w("IBKR \($0.lowercased())")] } ?? [])

            let head = context.makeHead(
                eyebrowBold: chartSym,
                eyebrowMuted: companyName,
                answerValue: headFirst,
                answerTone: .plain,
                answerWord: "",
                pillText: n.isUnread ? "Unread" : nil,
                pillTone: .accent,
                sentence: said.joined(separator: " \u{00B7} "),
                rightColumnMode: .none,
                quotedSymbol: nil,
                isMutedAName: true
            )

            return PeekKindPayload(
                kind: .notification,
                accessibilityLabel: context.localizer.slotted("peek.notice.preview", ["title": shownTitle]),
                bodyHeight: PeekPanelMetrics.bodyHeight,
                usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
                titleBar: context.makeTitleBar(
                    glyphName: glyph.name,
                    glyphTone: glyph.tone,
                    title: headFirst,
                    kindLabel: "Notification",
                    openTooltip: w("\(primaryLabel.replacingOccurrences(of: "\u{2026}", with: "")) in the order window")
                ),
                head: head,
                tabRow: tabRow,
                stage: worded(stage),
                optionTimeLeftStrip: nil,
                overviewFacts: overviewFacts.map(wording.fact),
                severalTable: nil,
                bookTab: nil,
                newsItems: [],
                newsSourceCaption: nil,
                detailGroups: detailGroups.map(wording.detailGroup),
                commandBar: wording.commandBar(cmdBar),
                footer: PeekFooterViewModel(isVisible: true, text: w(footText), iconName: "warning"),
                openReturnAction: .notificationPrimary(notificationId: n.id),
                isWorded: true
            )
        }

        // General notifications (`fill`, `order`, `priceAlert`, `optionRisk`, `connection`, `system`)
        let levelPrice = hasOwnSymbol ? n.stockLevel : nil
        // What the notice itself knows: the price of its fill, or the one at which the alert sounded. A candle only tells where it began (A111).
        let priceTold: Double? = switch n.kind {
        case .fill: levelPrice
        // The premium of an option is no price of the stock; of an alert that sounded several times the last one counts.
        case .priceAlert where levelPrice != nil:
            n.facts.last { $0.label == "Triggered" || $0.label.hasPrefix("Sound ") || $0.label.hasPrefix("Silent ") }.flatMap { soundedPrice(in: $0.value) }
        default: nil
        }
        let pxAtMoment = priceTold ?? context.price(chartSym, at: n.timestamp) ?? .nan

        let isSoldTitle = n.title.hasPrefix("Sold ")
        let markerAndLevelTone: PeekRailTone = {
            switch n.kind {
            case .fill: return isSoldTitle ? .down : .up
            case .order: return n.order?.draft.side == .sell ? .down : .up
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
        if let lvPx = levelPrice {
            let span: PeekLevelTimeSpan? = (n.kind == .optionRisk)
                ? nil
                : PeekLevelTimeSpan(from: noticeMoment, to: nil)
            levels.append(
                PeekStageLevelSpec(
                    id: "note-lv",
                    price: lvPx,
                    priceText: KeelFormat.price(lvPx),
                    tone: n.kind == .priceAlert ? .warn : markerAndLevelTone,
                    label: levelLabel,
                    line2: PeekStageBuilder.awayText(price: lvPx, from: lastPx),
                    iconName: n.kind == .priceAlert ? "bell" : nil,
                    span: span
                )
            )
        }

        let markerPx = n.kind == .fill ? levelPrice ?? pxAtMoment : pxAtMoment
        let markers: [PeekStageMarkerSpec] = [
            PeekStageMarkerSpec(
                id: "mk-note",
                moment: noticeMoment,
                price: markerPx,
                tone: markerSemanticTone,
                label: mark(whenText),
                dayLabel: mark(markDay)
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
            decimals: dp,
            clock: context.clock.shownClock
        )

        // Pack Overview facts into at most 3 rows (`R9`), widening orphaned single-column cells (`notification.js` lines 90-98)
        // The room is measured with the English words: the rows are the same in both languages.
        var candidates: [(key: String, value: String, tip: String?)] = n.facts.map { ($0.label, $0.value, nil) }
        var shownFacts = told.facts.map { (key: $0.label, value: $0.value) }
        if hasOwnSymbol {
            if n.kind != .optionRisk {
                let heldVal = stockPos.map { "\(KeelFormat.quantity($0.quantity)) @ \(KeelFormat.price($0.averagePrice))" } ?? noPosition
                candidates.append(("Held now", heldVal, nil))
            }
            candidates.append(("\(chartSym) then", KeelFormat.price(pxAtMoment), "At \(whenText) ET, \(dayWord == "Today" ? "today" : dayWord)"))
        } else {
            candidates.append(("Time", "\(dayWord), \(whenText)", nil))
        }

        shownFacts += candidates.dropFirst(shownFacts.count).map { (key: w($0.key), value: w($0.value)) }

        struct PackedFact {
            let key: String
            let value: String
            var isWide: Bool
            let tip: String?
        }
        var packed: [PackedFact] = []
        var col = 0
        var usedRows = 0
        for (place, item) in candidates.enumerated() {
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
            packed.append(PackedFact(key: shownFacts[place].key, value: shownFacts[place].value, isWide: wide, tip: item.tip.map(w)))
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
                rows: [sentence("dw-lead", !told.lead.isEmpty ? told.lead : (!shownBody.isEmpty ? shownBody : shownTitle))]
            )
        ]
        if !told.guidance.isEmpty {
            detailGroups.append(
                PeekDetailGroupViewModel(
                    id: "g-todo",
                    title: "What to do",
                    rows: [sentence("dt-todo", told.guidance)]
                )
            )
        }
        // A bulletin has none: then there is no heading either.
        if !told.facts.isEmpty { detailGroups.append(factsGroup) }
        if hasOwnSymbol {
            var nowRows: [PeekFactRowViewModel] = [
                PeekStageBuilder.textFact(id: "dnow-last", label: "Last", value: KeelFormat.price(lastPx)),
                PeekStageBuilder.textFact(
                    id: "dnow-held",
                    label: "Held",
                    value: stockPos.map { "\(KeelFormat.quantity($0.quantity)) @ \(KeelFormat.price($0.averagePrice))" } ?? noPosition
                )
            ]
            if let lvPx = levelPrice {
                nowRows.append(
                    PeekStageBuilder.textFact(
                        id: "dnow-lv",
                        label: "The price \(KeelFormat.price(lvPx)) against the last",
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
                        ? noOrder
                        : wordedOrders,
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
        let answer = told.answer(fitting: maxAnsChars)

        // "Connection lost", and how long beside it.
        let span = n.kind == .connection && !answer.isWholeTitle
            ? EngineText.englishTemplate("notifications.text.lostFor").slots(in: n.title)?["span"] : nil
        let lostForSuffix = span.map { "for \($0)" } ?? ""

        let sayPrefix: String
        if !answer.isWholeTitle {
            sayPrefix = "\(headFirst) \u{00B7} "
        } else if headParts.count > 1 {
            sayPrefix = "\(headParts.dropFirst().joined(separator: " \u{00B7} ")) \u{00B7} "
        } else {
            sayPrefix = ""
        }
        let timeClause = isToday ? whenText : "\(nWall.calendarDate.shortLabel) \(whenText)"
        let sayText = sayPrefix + w("\(timeClause) \u{00B7} \(notificationSingularWord(n.kind))")

        var buttons: [PeekCommandButtonViewModel] = []
        if let goLabel = goButtonTitle {
            let tip: String
            switch n.destination {
            case "chart": tip = "Open \(chartSym) on Trade"
            case "filled": tip = "Show it in Portfolio \u{203A} Filled"
            case "orders": tip = "Show it in Portfolio \u{203A} Orders"
            case NotificationDestination.positions.rawValue: tip = context.localizer.string("peek.notice.showPositionTip")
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

        // Whose word it is: IBKR's in a bulletin, else Keel's. An entry about the connection names no program (`A201`).
        let eyebrowBold = hasOwnSymbol ? chartSym : n.kind == .connection ? "Connection" : n.isBulletin ? "IBKR" : "Keel"
        let eyebrowMuted = hasOwnSymbol ? companyName : w("no symbol \u{00B7} \(chartSym)\u{2019}s chart shows the time")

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
            answerValue: answer.text,
            answerTone: .plain,
            answerWord: lostForSuffix,
            pillText: pillText,
            pillTone: needsActionNow ? .warn : .accent,
            sentence: sayText,
            rightColumnMode: .none,
            quotedSymbol: nil,
            isMutedAName: true
        )

        return PeekKindPayload(
            kind: .notification,
            accessibilityLabel: context.localizer.slotted("peek.notice.preview", ["title": shownTitle]),
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: glyph.name,
                glyphTone: glyph.tone,
                title: answer.text,
                kindLabel: "Notification",
                openTooltip: w(goButtonTitle?.replacingOccurrences(of: "\u{2026}", with: "") ?? "Hide the preview")
            ),
            head: head,
            tabRow: tabRow,
            stage: worded(stage),
            optionTimeLeftStrip: nil,
            overviewFacts: overviewFacts,
            severalTable: nil,
            bookTab: nil,
            newsItems: [],
            newsSourceCaption: nil,
            detailGroups: detailGroups.map(wording.detailGroup),
            commandBar: wording.commandBar(context.makeCommandBar(buttons: buttons, moreItems: moreItems)),
            footer: PeekFooterViewModel(isVisible: true, text: w(footText), iconName: footIcon),
            openReturnAction: .notificationPrimary(notificationId: n.id),
            isWorded: true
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
        let dp = PeekStageBuilder.priceDecimals(forPrice: q.shownPrice)
        let lastPx = q.shownPrice ?? .nan
        let prevClose = q.previousClose ?? .nan
        let chg = q.change ?? .nan
        let chgPct = q.changePercent ?? .nan
        let isOnlyClose = q.closeWithoutTrade != nil
        let openPx = q.open ?? .nan
        let indexName = inst?.name ?? sym
        let proxySymbol = inst?.proxyETFSymbol
        let isInverse = Contract.risesWithFear(sym)

        // Stage levels: `Last` and `"Prev. close"` (shortened to fit 22-char rail line-1 budget with 4-digit index prices, `PANEL.md` §3.2 row 10)
        let levels: [PeekStageLevelSpec] = [
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.price(lastPx),
                tone: .last,
                label: "Last",
                line2: context.timeOfLast(q)
            ),
            PeekStageLevelSpec(
                id: "prev",
                price: prevClose,
                priceText: KeelFormat.price(prevClose),
                tone: .plain,
                label: "Prev. close",
                line2: isOnlyClose ? "" : PeekStageBuilder.awayText(price: prevClose, from: lastPx)
            )
        ].filter { !isOnlyClose || $0.id != "last" }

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
            decimals: dp,
            clock: context.clock.shownClock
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
                tooltip: "Open against the previous close \(KeelFormat.price(prevClose))"
            )
        } else {
            gapFact = PeekStageBuilder.signedFact(
                id: "f-gap",
                label: "Gap at the open",
                value: gap,
                decimals: dp,
                riseAndFall: context.riseAndFall,
                tooltip: "Open against the previous close \(KeelFormat.price(prevClose))"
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
                value: KeelFormat.price(prevClose)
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
            PeekStageBuilder.textFact(id: "f-open", label: "Open", value: KeelFormat.price(openPx)),
            gapFact,
            PeekStageBuilder.meterFact(
                id: "f-reg",
                label: "Regular session",
                valueText: inRegular ? leftFormatted : "Closed",
                percent: donePct,
                // VIX has longer hours of its own.
                tooltip: Contract.risesWithFear(sym) ? "" : "An index is calculated 9:30 AM to \(KeelFormat.timeOfDay(minute: regEnd)) ET only"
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
            answerValue: KeelFormat.price(lastPx),
            answerTone: .plain,
            answerWord: context.localizer.closeInPlaceOfChange(q) ?? PeekStageBuilder.changeText(chg, decimals: dp),
            answerWordTone: wordTone,
            pillText: chgPct.isFinite ? KeelFormat.percent(chgPct, decimals: 2) : nil,
            pillTone: pillTone,
            sentence: proxySymbol.map { "View only \u{00B7} \($0) follows this index" } ?? "View only \u{00B7} no ETF in Keel follows it",
            rightColumnMode: .side,
            quotedSymbol: sym,
            isMutedAName: true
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
