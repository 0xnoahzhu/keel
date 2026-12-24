import Foundation
import KeelDomain
import KeelStorage

// MARK: - Kinds 1, 2, & 11 (`QK1` Stock Position, `QK2` Option Position, `QK11` Several Positions)

/// Pure presentation builders for Peek position kinds (`PANEL.md` §3.2 rows 1, 2, and 11; `r13/kinds/{position,optionpos,several}.js`).
public enum PeekPositionKinds: Sendable {
    /// Where an alert is watched, for the group that lists the alerts of an option.
    private static let alertProvenanceNote = "Keel watches this while it is open. To act while Keel is closed, make it an order at IB with a price condition."


    // MARK: - Shared Order Label Helpers (`QKO` in `position.js`)

    public static func orderTypeWord(_ rawType: String) -> String {
        switch rawType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "STP": return "stop"
        case "LMT": return "limit"
        case "MKT": return "market"
        case "STP LMT", "STP_LMT": return "stop limit"
        case "TRAIL": return "trailing stop"
        case "TRAIL LIMIT": return "trailing stop limit"
        case "TRAIL MIT": return "trailing market if touched"
        case "MIT": return "market if touched"
        case "LIT": return "limit if touched"
        case "MTL": return "market to limit"
        case "MOC": return "market on close"
        case "LOC": return "limit on close"
        case "MIDPRICE": return "midprice"
        case "REL": return "relative"
        case "SNAP MID": return "snap to midpoint"
        case "SNAP MKT": return "snap to market"
        default: return rawType.lowercased()
        }
    }

    /// The type in words. An order for the open is a limit or a market order for IBKR: only its time in force names the auction.
    public static func orderTypeWord(_ order: Order) -> String {
        let word = orderTypeWord(order.orderType)
        return order.tif == .opg && ["limit", "market"].contains(word) ? "\(word) on open" : word
    }

    public static func orderSideAndTypeWord(_ order: Order) -> String {
        "\(order.side.label) \(orderTypeWord(order))"
    }

    public static func primaryOrderPrice(_ order: Order) -> Double? {
        order.relevantStopPrice
            ?? order.relevantLimitPrice
            ?? order.relevantTriggerPrice
            ?? order.relevantTrailStopPrice
            ?? order.relevantPriceCap
    }

    /// The price behind the words of an order. A stop limit is called by its limit, as in the table of orders and in the order window;
    /// its stop price stands at its line and in its sentence.
    public static func titlePrice(_ order: Order) -> Double? {
        let isStopLimit = ["STP LMT", "STP_LMT"].contains(order.orderType.uppercased())
        return (isStopLimit ? order.relevantLimitPrice : nil) ?? primaryOrderPrice(order)
    }

    public static func orderTitle(_ order: Order) -> String {
        let base = orderSideAndTypeWord(order)
        if let px = titlePrice(order) {
            return "\(base) \(order.isCombo ? KeelFormat.priceDistance(px) : KeelFormat.price(px, isOption: order.contract.kind == .option))"
        }
        return base
    }

    public static func lowercaseFirst(_ text: String) -> String {
        guard let first = text.first else { return "working" }
        return String(first).lowercased() + text.dropFirst()
    }

    public static func activePriceAlerts(for symbol: String, in alerts: [AlertRule]) -> [(rule: AlertRule, price: Double, operatorWord: String)] {
        alerts.compactMap { rule in
            guard rule.isEnabled,
                  rule.subject.underlyingSymbol == symbol,
                  (rule.subject.category != .option || !rule.condition.kind.watchesOptionContract),
                  let px = rule.chartLevelPrice,
                  px.isFinite,
                  px > 0 else {
                return nil
            }
            let opWord: String
            switch rule.condition.kind {
            case .fallsBelow, .askFallsBelow:
                opWord = "below"
            default:
                opWord = "above"
            }
            return (rule: rule, price: px, operatorWord: opWord)
        }
    }

    // MARK: - Kind 1 (`QK1`): Stock / ETF Position (`PANEL.md` §3.2 row 1, `position.js`)

    internal static func buildStockPosition(
        position: Position,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let row = context.positionRowsById[position.id]
        let sym = position.contract.symbol
        let q = context.quote(forSymbol: sym)
        // What has not arrived is not a number: every text made of it is `—`.
        let lastPx = row?.lastPrice ?? position.marketPrice ?? q.last ?? .nan
        let dp = max(
            KeelFormat.averagePriceDecimals(position.averagePrice),
            PeekStageBuilder.priceDecimals(forPrice: lastPx)
        )
        let inst = context.instrument(sym)
        let companyName = position.contract.name ?? inst?.name ?? sym
        let isLong = position.quantity >= 0
        let heldWord = isLong ? "Held" : "Short"
        let absQty = abs(position.quantity)
        let qtyStr = KeelFormat.quantity(absQty)
        // An order takes whole shares only; of a part of one alone nothing can be sold.
        let wholeQty = absQty.wholeShares
        let partReason = OrderDescriber.lessThanOneShareText(held: position.quantity, contract: position.contract)

        let mv = row?.marketValue ?? position.marketValue ?? (Double(position.quantity) * lastPx * Double(position.multiplier))
        let netLiq = context.account.netLiquidation > 0 ? context.account.netLiquidation : Double.nan
        let pctNetLiq = row?.percentOfNetLiquidation ?? ((mv / netLiq) * 100.0)
        let unrealized = row?.unrealizedPnL
            ?? position.unrealizedPnL
            ?? position.computedUnrealizedPnL
            ?? ((lastPx - position.averagePrice) * Double(position.quantity) * Double(position.multiplier))
        let unrealizedPct = row?.unrealizedPercent
            ?? position.computedUnrealizedPercent
            ?? ((abs(position.costBasis) > 0) ? (unrealized / abs(position.costBasis)) * 100.0 : .nan)
        let dayPnL = row?.dayPnL ?? position.dayPnL ?? .nan

        // Working orders attached to this stock/ETF position
        let workingOrders = context.openOrders.filter { ord in
            ord.status.isWorking
                && ord.contract.symbol == sym
                && ord.isOnShares
        }
        let firstOrder = workingOrders.first
        let priceAlerts = activePriceAlerts(for: sym, in: context.alerts)

        func consequenceAgainstCost(_ order: Order) -> Double? {
            guard let px = primaryOrderPrice(order) else { return nil }
            if order.side == .sell && isLong {
                return (px - position.averagePrice) * Double(min(order.remainingQuantity, absQty))
            }
            if order.side == .buy && !isLong {
                return (position.averagePrice - px) * Double(min(order.remainingQuantity, absQty))
            }
            return nil
        }

        // Levels: active alerts, Last, Average cost, working orders
        var levels: [PeekStageLevelSpec] = priceAlerts.map { item in
            PeekStageLevelSpec(
                id: "alert-\(item.rule.id)",
                price: item.price,
                priceText: KeelFormat.price(item.price),
                tone: .warn,
                label: "Alert \(item.operatorWord)",
                line2: PeekStageBuilder.awayText(price: item.price, from: lastPx),
                iconName: "bell"
            )
        }

        levels.append(
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.price(lastPx),
                tone: .last,
                label: "Last",
                line2: "\(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
            )
        )
        levels.append(
            PeekStageLevelSpec(
                id: "avg",
                price: position.averagePrice,
                priceText: KeelFormat.averagePrice(position.averagePrice),
                tone: .avg,
                label: "Average cost",
                line2: PeekStageBuilder.awayText(price: position.averagePrice, from: lastPx)
            )
        )

        for ord in workingOrders {
            guard let px = primaryOrderPrice(ord) else { continue }
            let desc = OrderDescriber.describe(
                ord,
                context: OrderDescriptionContext(quote: q, now: context.clock.timestamp)
            )
            let stateText = lowercaseFirst(desc.state)
            let conseq = consequenceAgainstCost(ord)
            let l3Text: String? = conseq.map { val in
                let numText = val < 0 ? KeelFormat.decimal(val, decimals: 2) : KeelFormat.signed(val, decimals: 2)
                return "\(numText) against cost"
            }
            let l3Tone: PeekRailTone? = conseq.map { $0 >= 0 ? .up : .down }
            levels.append(
                PeekStageLevelSpec(
                    id: "ord-\(ord.id)",
                    price: px,
                    priceText: KeelFormat.price(px),
                    tone: ord.side == .sell ? .down : .up,
                    label: "\(orderSideAndTypeWord(ord)) \u{00D7} \(KeelFormat.quantity(ord.remainingQuantity))",
                    line2: "\(PeekStageBuilder.awayText(price: px, from: lastPx)) \u{00B7} \(stateText)",
                    line3: l3Text,
                    line3Tone: l3Tone
                )
            )
        }

        let series = context.series(for: sym, range: context.selectedRange)
        let stage = PeekStageBuilder.buildPriceStage(
            bars: series.bars,
            range: context.selectedRange,
            mode: series.mode,
            interval: series.interval,
            levels: levels,
            statusText: series.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: dp
        )

        let tabs: [PeekTabId] = [.overview, .book, .news, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: context.selectedRange))
        let activeTab = tabRow.activeTab

        let usualPct = PeekStageBuilder.usualVolumePercent(
            volume: q.volume,
            averageVolume: q.averageVolume ?? inst?.averageVolume
        )
        let usualText = usualPct.map { "\($0)%" } ?? KeelFormat.emDash
        let regLow = q.low ?? .nan
        let regHigh = q.high ?? .nan

        let orderFact: PeekFactRowViewModel
        if let ord = firstOrder {
            let extraSuffix = workingOrders.count > 1 ? " +\(workingOrders.count - 1)" : ""
            let chipText = "\(orderTitle(ord)) \u{00D7} \(KeelFormat.quantity(ord.remainingQuantity))\(extraSuffix)"
            orderFact = PeekStageBuilder.chipFact(
                id: "f-ord",
                label: workingOrders.count > 1 ? "Orders" : "Order",
                text: chipText,
                tone: .accent,
                iconName: ord.side == .sell ? "arrow-down-right" : "arrow-up-right"
            )
        } else {
            orderFact = PeekStageBuilder.textFact(
                id: "f-ord",
                label: "Order",
                value: "None working",
                tone: .muted,
                riseAndFall: context.riseAndFall
            )
        }

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            PeekStageBuilder.textFact(
                id: "f-mv",
                label: "Market value",
                value: KeelFormat.decimal(mv, decimals: 2),
                riseAndFall: context.riseAndFall
            ),
            PeekStageBuilder.signedFact(
                id: "f-day",
                label: "Day P&L",
                value: dayPnL,
                decimals: 2,
                riseAndFall: context.riseAndFall
            ),
            PeekStageBuilder.meterFact(
                id: "f-share",
                label: "Share of net liq.",
                valueText: "\(KeelFormat.decimal(pctNetLiq, decimals: 1))%",
                percent: abs(pctNetLiq)
            ),
            PeekStageBuilder.textFact(
                id: "f-vol",
                label: "Volume",
                value: KeelFormat.volume(q.volume),
                riseAndFall: context.riseAndFall,
                note: "\(usualText) of a usual day",
                tooltip: "Since 8:00 PM, against a usual whole day"
            ),
            orderFact,
            PeekStageBuilder.rangeFact(
                id: "f-range",
                label: "Regular range",
                low: regLow,
                high: regHigh,
                at: lastPx,
                decimals: dp,
                tooltip: "High and low of the Regular session, \(context.clock.regularHoursText(on: context.clock.tradeDate))"
            )
        ])

        // Details groups
        let b5 = context.fiveMinuteBars(for: sym)
        let nightLo = b5.map(\.low).min() ?? regLow
        let nightHi = b5.map(\.high).max() ?? regHigh
        let exchangeName = (inst?.primaryExchange ?? position.contract.primaryExchange)
            .map(PeekStageBuilder.displayExchangeName) ?? KeelFormat.emDash

        var posRows: [PeekFactRowViewModel] = [
            PeekStageBuilder.textFact(
                id: "d-qty",
                label: "Quantity",
                value: "\(isLong ? "" : "Short ")\(qtyStr) shares"
            ),
            PeekStageBuilder.textFact(
                id: "d-avg",
                label: "Average cost",
                value: KeelFormat.averagePrice(position.averagePrice)
            ),
            PeekStageBuilder.textFact(
                id: "d-basis",
                label: "Cost basis",
                value: KeelFormat.decimal(position.costBasis, decimals: 2)
            ),
            PeekStageBuilder.signedFact(
                id: "d-unr",
                label: "Unrealized",
                value: unrealized,
                decimals: 2,
                percent: unrealizedPct,
                riseAndFall: context.riseAndFall
            )
        ]
        if let ord = firstOrder, let v0 = consequenceAgainstCost(ord), let px = primaryOrderPrice(ord) {
            posRows.append(
                PeekStageBuilder.signedFact(
                    id: "d-if-fill",
                    label: "Against cost, if the \(orderTypeWord(ord)) fills at \(KeelFormat.price(px))",
                    value: v0,
                    decimals: 2,
                    riseAndFall: context.riseAndFall,
                    isWide: true
                )
            )
        }

        let quoteGroup = PeekDetailGroupViewModel(
            id: "g-quote",
            title: "Quote",
            rows: [
                PeekStageBuilder.textFact(id: "d-ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.price(q.bid)) \u{00D7} \(KeelFormat.price(q.ask))"),
                PeekStageBuilder.textFact(id: "d-sz", label: "Sizes", value: "\(KeelFormat.integer(q.bidSize)) \u{00D7} \(KeelFormat.integer(q.askSize))"),
                PeekStageBuilder.textFact(id: "d-open", label: "Open", value: KeelFormat.price(q.open)),
                PeekStageBuilder.textFact(id: "d-prev", label: "Previous close", value: KeelFormat.price(q.previousClose)),
                PeekStageBuilder.textFact(id: "d-reg", label: "Regular range", value: "\(KeelFormat.price(regLow)) \u{2013} \(KeelFormat.price(regHigh))"),
                PeekStageBuilder.textFact(id: "d-night", label: "Since 8:00 PM", value: "\(KeelFormat.price(nightLo)) \u{2013} \(KeelFormat.price(nightHi))"),
                PeekStageBuilder.textFact(id: "d-vwap", label: "VWAP", value: KeelFormat.averagePrice(q.vwap)),
                PeekStageBuilder.textFact(id: "d-lsz", label: "Last size", value: KeelFormat.integer(q.lastSize))
            ]
        )

        var detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(id: "g-pos", title: "Position", rows: posRows)
        ] + (context.dilutedCost.map { [PeekDetailGroupViewModel($0)] } ?? []) + [quoteGroup]

        for (idx, ord) in workingOrders.enumerated() {
            let desc = OrderDescriber.describe(ord, context: OrderDescriptionContext(quote: q, now: context.clock.timestamp))
            let placedDate = context.orderPlacedAtById[ord.id]
            let placedText: String
            if let placedDate {
                let wall = EasternWallTime(date: placedDate)
                let dayPrefix = wall.calendarDate == context.clock.calendarDate ? "Today" : wall.calendarDate.shortLabel
                placedText = "\(dayPrefix) \(KeelFormat.timeOfDay(minute: wall.minuteOfDay)) \u{00B7} IB id \(ord.orderId)"
            } else {
                placedText = "IB id \(ord.orderId)"
            }
            let grpTitle = workingOrders.count > 1 ? "Order \(idx + 1) of \(workingOrders.count)" : "Order on this position"
            detailGroups.append(
                PeekDetailGroupViewModel(
                    id: "g-ord-\(ord.id)",
                    title: grpTitle,
                    rows: [
                        PeekStageBuilder.textFact(id: "do-s-\(ord.id)", label: "Order", value: PeekStageBuilder.nonBreakingClockAndParens(context.orderSentence(ord, quote: q, schedule: .schedule(for: ord.contract))), isWide: true, isTall: true),
                        PeekStageBuilder.textFact(id: "do-st-\(ord.id)", label: "State", value: desc.state),
                        PeekStageBuilder.textFact(id: "do-id-\(ord.id)", label: "Order id", value: placedText),
                        PeekStageBuilder.textFact(id: "do-n-\(ord.id)", label: "Note", value: desc.stateNote, isWide: true, isTall: true)
                    ]
                )
            )
        }

        let yearRange = context.week52Range(sym, quote: q)
        let earnText: String
        if let earn = inst?.earnings {
            earnText = "\(earn.shortLabel), \(earn.timing.rawValue) (est.)"
        } else {
            earnText = inst?.hasFacts == true ? "None given" : KeelFormat.emDash
        }

        detailGroups.append(
            PeekDetailGroupViewModel(
                id: "g-sym",
                title: "Symbol",
                rows: [
                    PeekStageBuilder.rangeFact(
                        id: "ds-52",
                        label: "52-week range",
                        low: yearRange?.low ?? .nan,
                        high: yearRange?.high ?? .nan,
                        at: lastPx,
                        tick: position.averagePrice,
                        decimals: dp,
                        tooltip: "The dot is the last price, the tick the average cost",
                        isWide: true
                    ),
                    PeekStageBuilder.textFact(id: "ds-iv", label: "Implied volatility", value: PeekStageBuilder.percentText(q.optionImpliedVolatility ?? inst?.impliedVolatility)),
                    PeekStageBuilder.textFact(id: "ds-hv", label: "Historical volatility", value: PeekStageBuilder.percentText(q.historicalVolatility ?? inst?.historicalVolatility)),
                    PeekStageBuilder.textFact(id: "ds-div", label: "Next dividend", value: PeekStageBuilder.dividendText(inst)),
                    PeekStageBuilder.textFact(id: "ds-earn", label: "Earnings", value: earnText),
                    PeekStageBuilder.textFact(id: "ds-short", label: "Shortable shares", value: KeelFormat.volume(q.shortableShares ?? inst?.shortableShares)),
                    PeekStageBuilder.textFact(id: "ds-ex", label: "Exchange", value: exchangeName)
                ]
            )
        )

        let bookTab = PeekStageBuilder.buildBookTab(symbol: sym, context: context)
        let newsResult = PeekStageBuilder.buildNewsTab(symbol: sym, context: context)

        let exitSide: OrderSide = isLong ? .sell : .buy
        let protectiveStop = ProtectiveStop.working(for: position, in: workingOrders, clientId: context.ownClientId)
        // A new stop starts two percent from the market. As long as there is no price, no stop is offered.
        var moreItems: [PeekMoreMenuItemViewModel] = []
        let newStop = ProtectiveStop.proposedPrice(for: position, quote: q, last: lastPx)
        if let protectiveStop {
            moreItems.append(
                PeekMoreMenuItemViewModel(
                    id: "more-stop", title: "Modify Stop\u{2026}", action: .modifyOrder(orderId: protectiveStop.id)
                )
            )
        } else if let newStop, partReason == nil {
            moreItems.append(
                PeekMoreMenuItemViewModel(
                    id: "more-stop",
                    title: "Add Stop\u{2026}",
                    action: .addProtectiveStop(
                        symbol: sym, side: exitSide, quantity: wholeQty, stopPrice: newStop
                    )
                )
            )
        }
        moreItems.append(
            PeekMoreMenuItemViewModel(
                id: "more-alert",
                title: "Alert\u{2026}",
                action: .openAlertWindow(symbol: sym, positionId: position.id, isOptionPosition: false)
            )
        )

        let exitOrders = workingOrders.filter { $0.side == exitSide }
        let footText: String
        let staying = exitOrders.filter { !$0.isPlacedByKeel(clientId: context.ownClientId) }
        if let other = staying.first {
            // Keel cannot cancel what another program placed: the review of the closing says the same.
            footText = staying.count < exitOrders.count
                ? "Closing cancels \(exitOrders.count - staying.count) of the \(exitOrders.count) orders on \(sym): the rest was placed in another app."
                : staying.count == 1
                ? "Closing leaves \(orderTitle(other)) \u{00D7} \(KeelFormat.quantity(other.remainingQuantity)) working: it was placed in another app."
                : "Closing leaves \(staying.count) orders on \(sym) working: they were placed in other apps."
        } else if exitOrders.count == 1, let single = exitOrders.first {
            footText = "Closing cancels \(orderTitle(single)) \u{00D7} \(KeelFormat.quantity(single.remainingQuantity))."
        } else if exitOrders.count > 1 {
            let sideWord = exitSide == .sell ? "sell" : "buy"
            footText = "Closing cancels the \(exitOrders.count) \(sideWord) orders on \(sym)."
        } else if let ord = firstOrder {
            footText = "Working on \(sym): \(orderTitle(ord)) \u{00D7} \(KeelFormat.quantity(ord.remainingQuantity))."
        } else {
            footText = "No working order on \(sym)."
        }

        let reduceQty = min(100, max(1, wholeQty))
        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-add",
                    title: "Add\u{2026}",
                    // One letter, one side: B buys and S sells, also where a short position grows by selling.
                    keyCap: isLong ? "B" : "S",
                    tooltip: "\(isLong ? "Buy more " : "Sell more ")\(sym) in the order window",
                    tooltipAlignment: .leading,
                    action: .addToPosition(symbol: sym, side: isLong ? .buy : .sell)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-reduce",
                    title: "Reduce\u{2026}",
                    keyCap: isLong ? "S" : "B",
                    tooltip: "\(isLong ? "Sell part of the " : "Buy back part of the ")\(qtyStr) shares in the order window",
                    tooltipAlignment: .center,
                    action: .reducePosition(symbol: sym, side: exitSide, quantity: reduceQty),
                    isEnabled: partReason == nil,
                    disabledReason: partReason
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-close",
                    title: "Close\u{2026}",
                    keyCap: "C",
                    tooltip: "\(isLong ? "Sell all " : "Buy back all ")\(KeelFormat.integer(wholeQty)) shares: the review opens",
                    tooltipAlignment: .center,
                    action: .closePositionReview(positionId: position.id),
                    isEnabled: partReason == nil,
                    disabledReason: partReason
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
            moreItems: moreItems
        )

        var head = context.makeHead(
            eyebrowBold: sym,
            eyebrowMuted: companyName,
            answerValue: KeelFormat.signed(unrealized, decimals: 2),
            answerTone: PeekSemanticTone.directional(unrealized),
            answerWord: "unrealized",
            pillText: unrealizedPct.isFinite ? KeelFormat.percent(unrealizedPct, decimals: 2) : nil,
            pillTone: PeekSemanticTone.directional(unrealizedPct),
            sentence: "\(heldWord) \(qtyStr) @ \(KeelFormat.averagePrice(position.averagePrice))",
            rightColumnMode: .quote,
            quotedSymbol: sym
        )
        head.dilutedCost = context.dilutedCost

        return PeekKindPayload(
            kind: .stockPosition,
            accessibilityLabel: "Preview: \(sym), position",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "briefcase",
                title: sym,
                kindLabel: "Position",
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

    // MARK: - Kind 2 (`QK2`): Option Position (`PANEL.md` §3.2 row 2, `optionpos.js`)

    internal static func buildOptionPosition(
        position: Position,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let und = position.contract.symbol
        let optSpec = position.contract.option
        let isPut = (optSpec?.right ?? .put) == .put
        let rightWord = isPut ? "Put" : "Call"
        let strike = optSpec?.strike ?? .nan
        let expiryCode = optSpec?.expiry ?? ""
        let currentTD = context.clock.tradeDate
        let expiryTD = TradeDate(yyyymmdd: expiryCode) ?? currentTD
        let dte = OptionExpiryTime.daysLeft(until: expiryTD, at: context.clock.timestamp)
        let expShort = expiryTD.shortLabel
        let expLabel = expiryTD.label

        let q = context.quote(forSymbol: und)
        let undLast = q.last ?? .nan
        let inst = context.instrument(und)
        let companyName = inst?.name ?? position.contract.name ?? und

        let absContracts = abs(position.quantity.wholeShares)
        let mult = position.multiplier
        let shares = absContracts * mult
        let isShort = position.quantity < 0
        let sideWord = isShort ? "Short" : "Long"

        let row = context.positionRowsById[position.id]
        let mark = row?.lastPrice ?? position.marketPrice ?? .nan
        let chain = context.market.chain(und, expiry: expiryCode).value?.chain
        let chainRow = chain?.rows.first { abs($0.strike - strike) < 1e-6 }
        let chainQuote = isPut ? chainRow?.put : chainRow?.call
        let optBid = chainQuote?.bid ?? .nan
        let optAsk = chainQuote?.ask ?? .nan
        let optLast = chainQuote?.last ?? .nan
        let optIV = chainQuote?.impliedVolatility ?? position.greeks?.impliedVolatility
        let undIV = chain.map(\.impliedVolatility).flatMap { $0 > 0 ? $0 : nil } ?? q.optionImpliedVolatility ?? inst?.impliedVolatility
        let optVol = chainQuote?.volume
        let optOI = chainQuote?.openInterest

        let delta = position.greeks?.delta ?? chainQuote?.delta ?? .nan
        let gamma = position.greeks?.gamma ?? chainQuote?.gamma ?? .nan
        let theta = position.greeks?.theta ?? chainQuote?.theta ?? .nan
        let vega = position.greeks?.vega ?? chainQuote?.vega ?? .nan

        let posDelta = delta * Double(position.quantity) * Double(mult)
        let posTheta = theta * Double(position.quantity) * Double(mult)
        let posVega = vega * Double(position.quantity) * Double(mult)
        let posGamma = gamma * Double(position.quantity) * Double(mult)

        let breakeven = isPut ? (strike - position.averagePrice) : (strike + position.averagePrice)
        let otmDistance = isPut ? (undLast - strike) : (strike - undLast)
        let unrealized = row?.unrealizedPnL ?? position.unrealizedPnL ?? position.computedUnrealizedPnL ?? .nan
        let unrealizedPct = row?.unrealizedPercent ?? position.computedUnrealizedPercent ?? .nan
        let dayPnL = row?.dayPnL ?? position.dayPnL ?? .nan
        let mv = row?.marketValue ?? position.marketValue ?? (Double(position.quantity) * Double(mult) * mark)

        let strikeDisplay = strike.isFinite && (abs(strike.rounded() - strike) < 1e-6)
            ? KeelFormat.integer(Int(strike.rounded()))
            : KeelFormat.price(strike)
        let contractTitle = "\(und) \(expShort) \(strikeDisplay) \(rightWord)"
        let contractsWord = "\(absContracts) \(absContracts == 1 ? "contract" : "contracts")"

        let matchingAlert = activePriceAlerts(for: und, in: context.alerts).first
        let alertCoincidesWithStrike = matchingAlert.map { abs($0.price - strike) < 1e-6 } ?? false

        // Stage: UNDERLYING's chart with Last, Strike, optional underlying Alert, and Breakeven
        var levels: [PeekStageLevelSpec] = [
            PeekStageLevelSpec(
                id: "last",
                price: undLast,
                priceText: KeelFormat.price(undLast),
                tone: .last,
                label: "Last",
                line2: "\(und) \u{00B7} \(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
            ),
            PeekStageLevelSpec(
                id: "strike",
                price: strike,
                priceText: KeelFormat.price(strike),
                tone: .plain,
                label: "Strike",
                line2: PeekStageBuilder.awayText(price: strike, from: undLast),
                isCoincidentPair: alertCoincidesWithStrike
            )
        ]

        if let alert = matchingAlert {
            let l2 = alertCoincidesWithStrike
                ? "same price as the strike"
                : PeekStageBuilder.awayText(price: alert.price, from: undLast)
            levels.append(
                PeekStageLevelSpec(
                    id: "alert",
                    price: alert.price,
                    priceText: KeelFormat.price(alert.price),
                    tone: .warn,
                    label: "Alert \(alert.operatorWord)",
                    line2: l2,
                    iconName: "bell",
                    isCoincidentPair: alertCoincidesWithStrike
                )
            )
        }

        let lossDirectionWord = (isShort == isPut) ? "loss below" : "loss above"
        levels.append(
            PeekStageLevelSpec(
                id: "be",
                price: breakeven,
                priceText: KeelFormat.averagePrice(breakeven),
                tone: .avg,
                label: "Breakeven",
                line2: PeekStageBuilder.awayText(price: breakeven, from: undLast),
                line3: "\(lossDirectionWord) it at expiry",
                line3Tone: .down
            )
        )

        let series = context.series(for: und, range: context.selectedRange)
        let stage = PeekStageBuilder.buildPriceStage(
            bars: series.bars,
            range: context.selectedRange,
            mode: series.mode,
            interval: series.interval,
            levels: levels,
            statusText: series.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: 2
        )

        // Time-left calendar-day strip (`optionpos-time.html`)
        var dayCells: [PeekOptionDayCellViewModel] = []
        var tradingDaysCount = 0
        let today = context.clock.calendarDate
        for step in 0...dte {
            let date = today.addingCalendarDays(step)
            let isTrading = context.clock.schedule.isTradingDay(date)
            // From 8 PM on, today is a trading day that is over.
            if isTrading, date >= currentTD {
                tradingDaysCount += 1
            }
            dayCells.append(
                PeekOptionDayCellViewModel(
                    date: date,
                    isTradingDay: isTrading,
                    isToday: step == 0,
                    isExpiryDay: date == max(expiryTD, today)
                )
            )
        }
        let expCloseMinute = context.clock.closeMinuteET(on: max(expiryTD, today))
        let expCloseTimeText = KeelFormat.timeOfDay(minute: expCloseMinute)
        let timeStrip = PeekOptionTimeLeftStripViewModel(
            label: "Time left",
            days: dayCells,
            valueText: "\(dte) \(dte == 1 ? "day" : "days")",
            noteText: "to \(expLabel)",
            accessibilityLabel: "\(tradingDaysCount) trading days from today to \(expLabel)",
            tooltip: "\(tradingDaysCount) trading days, today included \u{00B7} the last ends \(expCloseTimeText) ET on \(expLabel)"
        )

        // Overview 4 facts (under the wide Time left strip -> zero scroll!)
        let closeCostFact: PeekFactRowViewModel
        if isShort {
            let countPhrase = absContracts == 1 ? "the contract" : (absContracts == 2 ? "both contracts" : "all \(absContracts) contracts")
            closeCostFact = PeekStageBuilder.textFact(
                id: "f-buyback",
                label: "To buy back",
                value: KeelFormat.decimal(optAsk * Double(shares), decimals: 2),
                note: "at \(KeelFormat.price(optAsk, isOption: true))",
                tooltip: "What closing \(countPhrase) at the ask would cost: \(KeelFormat.price(optAsk, isOption: true)) \u{00D7} \(shares)"
            )
        } else {
            closeCostFact = PeekStageBuilder.textFact(
                id: "f-sell",
                label: "To sell",
                value: KeelFormat.decimal(optBid * Double(shares), decimals: 2),
                note: "at \(KeelFormat.price(optBid, isOption: true))",
                tooltip: "What closing at the bid would bring: \(KeelFormat.price(optBid, isOption: true)) \u{00D7} \(shares)"
            )
        }

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            PeekStageBuilder.signedFact(
                id: "f-theta",
                label: "Time decay",
                value: posTheta,
                decimals: 2,
                riseAndFall: context.riseAndFall,
                note: "a day",
                tooltip: "Theta \(KeelFormat.decimal(theta, decimals: 2)) a contract, \u{00D7} \(KeelFormat.quantity(position.quantity)) \u{00D7} \(mult), from IB"
            ),
            PeekStageBuilder.signedFact(
                id: "f-day",
                label: "Day P&L",
                value: dayPnL,
                decimals: 2,
                riseAndFall: context.riseAndFall
            ),
            PeekStageBuilder.textFact(
                id: "f-delta",
                label: "Delta",
                value: "\(KeelFormat.signed(posDelta, decimals: 0)) shares",
                note: "of \(und)",
                tooltip: "Behaves like \(KeelFormat.decimal(posDelta, decimals: 0)) \(und) shares now: delta \(KeelFormat.decimal(delta, decimals: 2)) a contract, from IB"
            ),
            closeCostFact
        ])

        // Pin risk check (`ANSWERS.md` T05: shown in the same place and style as the assignment warning, never as a second warning)
        let riskAlerts = OptionRiskEvaluator.evaluate(
            positions: [position],
            quotesBySymbol: [und: q],
            account: context.account,
            referenceTradeDate: currentTD,
            now: context.clock.timestamp
        )
        let pinRisk = riskAlerts.first(where: { $0.kind == .pinRisk })

        let strikeText = KeelFormat.price(strike)
        let sharesText = KeelFormat.integer(shares)
        let assignmentNotionalText = KeelFormat.decimal(strike * Double(shares), decimals: 2)
        let assignmentSentence: String
        if let pinRisk {
            assignmentSentence = pinRisk.text
        } else if isShort {
            assignmentSentence = "If \(und) closes \(isPut ? "below " : "above ")\(strikeText) on \(expLabel), you would be assigned and \(isPut ? "buy " : "sell ")\(sharesText) \(und) for \(assignmentNotionalText)."
        } else {
            assignmentSentence = "If \(und) closes \(isPut ? "below " : "above ")\(strikeText) on \(expLabel), the contracts would be exercised: you would \(isPut ? "sell " : "buy ")\(sharesText) \(und) for \(assignmentNotionalText)."
        }

        var expiryRows: [PeekFactRowViewModel] = [
            PeekStageBuilder.textFact(id: "de-exp", label: "Expires", value: expLabel, note: "\(dte) \(dte == 1 ? "day" : "days")"),
            PeekStageBuilder.textFact(id: "de-td", label: "Trading days left", value: String(tradingDaysCount), note: "today included"),
            PeekStageBuilder.textFact(id: "de-k", label: "Strike", value: strikeText),
            PeekStageBuilder.textFact(id: "de-be", label: "Breakeven at expiry", value: KeelFormat.averagePrice(breakeven)),
            PeekStageBuilder.textFact(
                id: "de-otm",
                label: isPut ? "Above the strike" : "Below the strike",
                value: KeelFormat.decimal(otmDistance, decimals: 2),
                note: PeekStageBuilder.percentText(otmDistance / undLast)
            ),
            PeekStageBuilder.textFact(id: "de-end", label: "Last day ends", value: "\(expCloseTimeText) ET"),
            PeekStageBuilder.sentenceFact(id: "de-assign", text: assignmentSentence)
        ]
        if let postExp = context.account.postExpiration {
            expiryRows.append(
                PeekStageBuilder.textFact(
                    id: "de-post",
                    label: "Margin after \(postExp.expiryLabel)",
                    value: KeelFormat.decimal(postExp.margin, decimals: 2),
                    note: "IB\u{2019}s outlook for the account",
                    tooltip: "IB\u{2019}s PostExpiration margin for the whole account",
                    isWide: true
                )
            )
        }

        let expiryKindWord = (expiryTD.weekday == .friday && expiryTD.day > 14 && expiryTD.day < 22) ? "Monthly" : "Weekly"

        var detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(
                id: "g-pos",
                title: "Position",
                rows: [
                    PeekStageBuilder.textFact(id: "dp-qty", label: "Quantity", value: "\(sideWord) \(contractsWord)"),
                    PeekStageBuilder.textFact(id: "dp-avg", label: "Average price", value: KeelFormat.averagePrice(position.averagePrice, isOption: true)),
                    PeekStageBuilder.textFact(id: "dp-mk", label: "Mark", value: KeelFormat.price(mark, isOption: true)),
                    PeekStageBuilder.textFact(id: "dp-mv", label: "Market value", value: KeelFormat.decimal(mv, decimals: 2)),
                    PeekStageBuilder.signedFact(id: "dp-unr", label: "Unrealized", value: unrealized, decimals: 2, percent: unrealizedPct, riseAndFall: context.riseAndFall),
                    PeekStageBuilder.signedFact(id: "dp-day", label: "Day P&L", value: dayPnL, decimals: 2, riseAndFall: context.riseAndFall),
                    PeekStageBuilder.textFact(id: "dp-prem", label: isShort ? "Premium received" : "Premium paid", value: KeelFormat.decimal(position.averagePrice * Double(shares), decimals: 2)),
                    PeekStageBuilder.textFact(id: "dp-close", label: isShort ? "Buy back at ask" : "Sell at bid", value: KeelFormat.decimal((isShort ? optAsk : optBid) * Double(shares), decimals: 2))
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
                    PeekStageBuilder.textFact(id: "dg-iv", label: "Implied volatility", value: PeekStageBuilder.percentText(optIV)),
                    PeekStageBuilder.textFact(id: "dg-uiv", label: "\(und) implied vol.", value: PeekStageBuilder.percentText(undIV))
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-posgreeks",
                title: "For the position",
                rows: [
                    PeekStageBuilder.textFact(id: "dpg-d", label: "Delta", value: "\(KeelFormat.signed(posDelta, decimals: 0)) shares"),
                    PeekStageBuilder.signedFact(id: "dpg-t", label: "Time decay", value: posTheta, decimals: 2, riseAndFall: context.riseAndFall, note: "a day"),
                    PeekStageBuilder.textFact(id: "dpg-v", label: "Vega", value: KeelFormat.signed(posVega, decimals: 2), note: "a point of IV"),
                    PeekStageBuilder.textFact(id: "dpg-g", label: "Gamma", value: KeelFormat.signed(posGamma, decimals: 1), note: "shares a 1.00 move")
                ]
            ),
            PeekDetailGroupViewModel(id: "g-expiry", title: "Expiry and assignment", rows: expiryRows)
        ]

        if let alert = matchingAlert {
            detailGroups.append(
                PeekDetailGroupViewModel(
                    id: "g-alert",
                    title: "Alert",
                    rows: [
                        PeekStageBuilder.textFact(id: "da-a", label: "Alert", value: "\(und) \(alert.operatorWord) \(KeelFormat.price(alert.price))", tone: .warn, riseAndFall: context.riseAndFall),
                        PeekStageBuilder.textFact(id: "da-k", label: "Watched by", value: "Keel"),
                        PeekStageBuilder.sentenceFact(id: "da-n", text: Self.alertProvenanceNote, tone: .muted)
                    ]
                )
            )
        }

        detailGroups.append(
            PeekDetailGroupViewModel(
                id: "g-contract",
                title: "Contract",
                rows: [
                    PeekStageBuilder.textFact(id: "dc-ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.price(optBid, isOption: true)) \u{00D7} \(KeelFormat.price(optAsk, isOption: true))"),
                    PeekStageBuilder.textFact(id: "dc-last", label: "Last", value: KeelFormat.price(optLast, isOption: true)),
                    PeekStageBuilder.textFact(id: "dc-vol", label: "Volume", value: KeelFormat.integer(optVol)),
                    PeekStageBuilder.textFact(id: "dc-oi", label: "Open interest", value: KeelFormat.integer(optOI)),
                    PeekStageBuilder.textFact(id: "dc-mult", label: "Multiplier", value: String(mult)),
                    PeekStageBuilder.textFact(id: "dc-kind", label: "Expiry", value: expiryKindWord)
                ]
            )
        )

        let tabs: [PeekTabId] = [.overview, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: context.selectedRange))

        let closeTitle = isShort ? "Buy to Close\u{2026}" : "Sell to Close\u{2026}"
        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-close",
                    title: closeTitle,
                    keyCap: "C",
                    tooltip: "\(isShort ? "Buy " : "Sell ")\(absContracts) to close in the order window",
                    tooltipAlignment: .leading,
                    action: .closePositionReview(positionId: position.id)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-chain",
                    title: "Open Chain",
                    keyCap: "O",
                    tooltip: "Open the \(und) option chain at \(expShort)",
                    tooltipAlignment: .center,
                    action: .openOptionChain(symbol: und, focusContract: position.contract)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-alert",
                    title: "Alert\u{2026}",
                    keyCap: nil,
                    tooltip: "\(matchingAlert != nil ? "Change the alert on " : "Make an alert on ")\(und)",
                    tooltipAlignment: .center,
                    action: .openAlertWindow(symbol: und, positionId: position.id, isOptionPosition: true)
                )
            ],
            moreItems: []
        )

        let footText: String
        if let pinRisk {
            footText = pinRisk.text
        } else if isShort {
            footText = "\(isPut ? "Below " : "Above ")\(strikeText) at the \(expShort) close: assigned \(sharesText) \(und) for \(assignmentNotionalText)."
        } else {
            footText = "\(isPut ? "Below " : "Above ")\(strikeText) at the \(expShort) close: exercised, \(sharesText) \(und) for \(assignmentNotionalText)."
        }

        let head = context.makeHead(
            eyebrowBold: contractTitle,
            eyebrowMuted: companyName,
            answerValue: KeelFormat.signed(unrealized, decimals: 2),
            answerTone: PeekSemanticTone.directional(unrealized),
            answerWord: "unrealized",
            pillText: unrealizedPct.isFinite ? KeelFormat.percent(unrealizedPct, decimals: 2) : nil,
            pillTone: PeekSemanticTone.directional(unrealizedPct),
            sentence: "\(sideWord) \(absContracts) @ \(KeelFormat.averagePrice(position.averagePrice, isOption: true)) \u{00B7} mark \(KeelFormat.price(mark, isOption: true)) \u{00B7} \(dte) \(dte == 1 ? "day" : "days") left",
            rightColumnMode: .quote,
            quotedSymbol: und
        )

        return PeekKindPayload(
            kind: .optionPosition,
            accessibilityLabel: "Preview: \(contractTitle), option position",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "options",
                title: contractTitle,
                kindLabel: "Option position",
                openTooltip: "Open the \(und) chain at \(expShort) \(strikeDisplay) \(rightWord)"
            ),
            head: head,
            tabRow: tabRow,
            stage: stage,
            optionTimeLeftStrip: timeStrip,
            overviewFacts: overviewFacts,
            severalTable: nil,
            bookTab: nil,
            newsItems: [],
            newsSourceCaption: nil,
            detailGroups: detailGroups,
            commandBar: cmdBar,
            footer: PeekFooterViewModel(
                isVisible: true,
                text: footText,
                iconName: pinRisk != nil ? "warning" : "info"
            ),
            openReturnAction: .openOptionChain(symbol: und, focusContract: position.contract)
        )
    }

    // MARK: - Kind 11 (`QK11`): Several Multi-Position `%` Comparison (`PANEL.md` §3.2 row 11, `several.js`)

    internal static func buildSeveralPositions(
        selectedPositions: [Position],
        lineOrderIds: [String],
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let range = context.selectedRange
        let stocks = selectedPositions.filter { $0.contract.kind != .option }
        let orderedStocks: [Position]
        if !lineOrderIds.isEmpty {
            let explicit = lineOrderIds.compactMap { id in stocks.first(where: { $0.id == id }) }
            let remaining = stocks.filter { s in !explicit.contains(where: { $0.id == s.id }) }
            orderedStocks = explicit + remaining
        } else {
            orderedStocks = stocks
        }

        let palette = PeekPlotLineStyle.multiSeriesPalette
        let drawnPairs: [(position: Position, style: PeekPlotLineStyle)] = Array(orderedStocks.prefix(3)).enumerated().map { idx, pos in
            (position: pos, style: palette[idx])
        }
        let swatchByPositionId = Dictionary(uniqueKeysWithValues: drawnPairs.map { ($0.position.id, $0.style) })

        func rebasedPercentSeries(for symbol: String) -> (bars: [Bar], interval: BarInterval, statusText: String?) {
            let raw = context.series(for: symbol, range: range)
            guard let firstBar = raw.bars.first else {
                return (bars: [], interval: raw.interval, statusText: raw.statusText)
            }
            let basePrice: Double
            if range == .oneDay {
                basePrice = context.quote(forSymbol: symbol).previousClose ?? firstBar.open
            } else {
                basePrice = firstBar.open
            }
            let denom = max(0.01, basePrice)
            func pct(_ v: Double) -> Double { ((v / denom) - 1.0) * 100.0 }
            let rebased = raw.bars.map { b in
                Bar(
                    timestamp: b.timestamp,
                    open: pct(b.open),
                    high: pct(b.high),
                    low: pct(b.low),
                    close: pct(b.close),
                    volume: b.volume,
                    vwap: b.vwap,
                    interval: b.interval,
                    session: b.session
                )
            }
            return (bars: rebased, interval: raw.interval, statusText: nil)
        }

        let rebasedList: [(position: Position, style: PeekPlotLineStyle, bars: [Bar], interval: BarInterval, statusText: String?)] = drawnPairs.map { pair in
            let s = rebasedPercentSeries(for: pair.position.contract.symbol)
            return (position: pair.position, style: pair.style, bars: s.bars, interval: s.interval, statusText: s.statusText)
        }

        // Without a stock among them the chart follows the stock behind the first option.
        let main = rebasedList.first { !$0.bars.isEmpty }.map { (bars: $0.bars, interval: $0.interval, statusText: $0.statusText) }
            ?? rebasedPercentSeries(for: (orderedStocks.first ?? selectedPositions.first)?.contract.symbol ?? "")
        let mainBars = main.bars

        let startLabel = (range == .oneDay) ? "Prev. close" : "Range start"
        let startLine2: String
        if range == .oneDay {
            startLine2 = "each line\u{2019}s 0%"
        } else if let firstBar = mainBars.first {
            startLine2 = PeekStageBuilder.tradeDate(of: firstBar, schedule: context.clock.schedule)
                .label(relativeToYear: context.clock.tradeDate.year)
        } else {
            startLine2 = "each line\u{2019}s 0%"
        }

        var levels: [PeekStageLevelSpec] = rebasedList.map { item in
            let endPct = item.bars.last?.close ?? .nan
            let sym = item.position.contract.symbol
            let lastPx = context.quote(forSymbol: sym).last ?? item.position.marketPrice ?? .nan
            return PeekStageLevelSpec(
                id: "leg-\(item.position.id)",
                price: endPct,
                priceText: KeelFormat.percent(endPct, decimals: 2),
                tone: .plain,
                label: sym,
                line2: "last \(KeelFormat.price(lastPx))",
                legendSwatch: item.style,
                fromEndOfSwatchLine: true
            )
        }
        levels.append(
            PeekStageLevelSpec(
                id: "zero",
                price: 0.0,
                priceText: KeelFormat.percent(0.0, decimals: 2),
                tone: .plain,
                label: startLabel,
                line2: startLine2
            )
        )

        let overlays: [PeekStageOverlaySeriesSpec] = rebasedList.map { item in
            PeekStageOverlaySeriesSpec(
                id: "line-\(item.position.id)",
                bars: item.bars,
                style: item.style
            )
        }

        let stage = PeekStageBuilder.buildPriceStage(
            bars: mainBars,
            range: range,
            mode: nil,
            interval: main.interval,
            levels: levels,
            overlaySeries: overlays,
            statusText: main.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: 2
        )

        let netLiq = context.account.netLiquidation > 0 ? context.account.netLiquidation : Double.nan
        var totalDayPnL = 0.0
        var totalUnrealized = 0.0
        var totalMarketValue = 0.0

        let tableRows: [PeekSeveralTableRowViewModel] = selectedPositions.map { pos in
            let row = context.positionRowsById[pos.id]
            let isOpt = pos.contract.kind == .option
            let sym = pos.contract.symbol
            let q = context.quote(forSymbol: sym)
            let lastPx = row?.lastPrice ?? (isOpt ? pos.marketPrice : (pos.marketPrice ?? q.last)) ?? .nan
            let mv = row?.marketValue ?? pos.marketValue ?? (Double(pos.quantity) * Double(pos.multiplier) * lastPx)
            let dayPnL = row?.dayPnL ?? pos.dayPnL ?? .nan
            let unr = row?.unrealizedPnL ?? pos.unrealizedPnL ?? pos.computedUnrealizedPnL ?? .nan
            let pctShare = row?.percentOfNetLiquidation ?? ((mv / netLiq) * 100.0)

            totalDayPnL += dayPnL
            totalUnrealized += unr
            totalMarketValue += mv

            let chgPct = isOpt ? nil : q.changePercent
            let chgTone: PeekSemanticTone = chgPct.map { PeekSemanticTone.directional($0) } ?? .muted
            let dayTone = PeekSemanticTone.directional(dayPnL)
            let unrTone = PeekSemanticTone.directional(unr)

            return PeekSeveralTableRowViewModel(
                id: "m-\(pos.id)",
                positionId: pos.id,
                symbolText: isOpt ? pos.contract.displayLabel : sym,
                swatchStyle: swatchByPositionId[pos.id],
                dayChangePercentText: chgPct.map { KeelFormat.percent($0, decimals: 2) } ?? KeelFormat.emDash,
                dayChangeTone: chgTone,
                dayChangeColorRole: chgTone.colorRole(riseAndFall: context.riseAndFall),
                dayPnLText: KeelFormat.signed(dayPnL, decimals: 2),
                dayPnLTone: dayTone,
                dayPnLColorRole: dayTone.colorRole(riseAndFall: context.riseAndFall),
                unrealizedText: KeelFormat.signed(unr, decimals: 2),
                unrealizedTone: unrTone,
                unrealizedColorRole: unrTone.colorRole(riseAndFall: context.riseAndFall),
                marketValueText: KeelFormat.decimal(mv, decimals: 2),
                netLiqShareText: "\(KeelFormat.decimal(pctShare, decimals: 1))%"
            )
        }

        let totalPctNetLiq = (totalMarketValue / netLiq) * 100.0
        var uniqueSymbols: [String] = []
        for pos in selectedPositions where !uniqueSymbols.contains(pos.contract.symbol) {
            uniqueSymbols.append(pos.contract.symbol)
        }
        let eyebrowSymbols: String
        if uniqueSymbols.count > 3 {
            eyebrowSymbols = "\(uniqueSymbols.prefix(3).joined(separator: " \u{00B7} ")) +\(uniqueSymbols.count - 3)"
        } else {
            eyebrowSymbols = uniqueSymbols.joined(separator: " \u{00B7} ")
        }

        let count = selectedPositions.count
        let hasMoreRows = count > 3
        let tableHeader = hasMoreRows ? "Symbol \u{00B7} \(count - 3) more \u{2193}" : "Symbol"
        let comparisonTable = PeekSeveralComparisonTableViewModel(
            symbolHeaderTitle: tableHeader,
            isScrollableWithBottomFade: hasMoreRows,
            rows: tableRows
        )

        let footText: String
        if stocks.count > 3 || stocks.count < count {
            let drawnNames = drawnPairs.map { $0.position.contract.symbol }.joined(separator: ", ")
            footText = "Lines: \(drawnNames). All \(count) are in the table."
        } else if range == .oneDay {
            footText = "Each line is its change from its previous close, in percent."
        } else {
            footText = "Each line is its change from the first bar of the range, in percent."
        }

        let tabRow = context.makeTabRow(tabs: [], chartTabs: [.overview], rangeMode: .chartRange(selected: range))
        let chartsAction = PeekCommandAction.openPositionsAsCharts(
            positionIds: selectedPositions.map(\.id),
            symbols: uniqueSymbols
        )

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-openascharts",
                    title: "Open as Charts",
                    keyCap: nil,
                    tooltip: "Open \(uniqueSymbols.joined(separator: ", ")) side by side on Charts",
                    tooltipAlignment: .leading,
                    action: chartsAction
                )
            ],
            moreItems: []
        )

        let head = context.makeHead(
            eyebrowBold: eyebrowSymbols,
            eyebrowMuted: context.frozenText ?? "selected in Positions",
            answerValue: KeelFormat.signed(totalDayPnL, decimals: 2),
            answerTone: PeekSemanticTone.directional(totalDayPnL),
            answerWord: "day P&L",
            pillText: "\(KeelFormat.decimal(totalPctNetLiq, decimals: 1))% of net liq.",
            pillTone: .plain,
            sentence: "\(count) positions \u{00B7} unrealized \(KeelFormat.signed(totalUnrealized, decimals: 2)) \u{00B7} value \(KeelFormat.decimal(totalMarketValue, decimals: 2))",
            rightColumnMode: .none,
            quotedSymbol: nil
        )

        return PeekKindPayload(
            kind: .severalPositions,
            accessibilityLabel: "Preview: \(count) positions",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: false,
            titleBar: context.makeTitleBar(
                glyphName: "layers",
                title: "\(count) positions",
                kindLabel: "Selection",
                openTooltip: "Open the \(count) as Charts"
            ),
            head: head,
            tabRow: tabRow,
            stage: stage,
            optionTimeLeftStrip: nil,
            overviewFacts: [],
            severalTable: comparisonTable,
            bookTab: nil,
            newsItems: [],
            newsSourceCaption: nil,
            detailGroups: [],
            commandBar: cmdBar,
            footer: PeekFooterViewModel(isVisible: true, text: footText, iconName: "info"),
            openReturnAction: chartsAction
        )
    }
}
