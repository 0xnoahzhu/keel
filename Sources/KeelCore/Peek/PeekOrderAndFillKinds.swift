import Foundation
import KeelDomain
import KeelStorage

// MARK: - Kinds 4, 5, 6, & 9 (`QK4` Working Order, `QK5` Fill, `QK6` Cancelled Order, `Q-P-Day` Trading Day)

/// Pure presentation builders for Peek order, execution fill, cancelled order, and trading-day replay kinds
/// (`PANEL.md` §3.2 rows 4, 5, 6, and 9; `r13/kinds/{order,fill,cancelled}.js`, `PANEL.md` §W.4 proved call 2).
public enum PeekOrderAndFillKinds: Sendable {

    /// Formats remaining covered trading minutes today (`QK4dur`, e.g. `"6 h 8 min"`).
    public static func formatRemainingDuration(minutes: Int) -> String {
        let clamped = max(0, minutes)
        let hours = clamped / 60
        let mins = clamped % 60
        if hours > 0 && mins > 0 {
            return "\(hours) h \(mins) min"
        }
        if hours > 0 {
            return "\(hours) h"
        }
        return "\(mins) min"
    }

    // MARK: - Kind 4 (`QK4`): Working Order (`PANEL.md` §3.2 row 4, `order.js`)

    internal static func buildWorkingOrder(
        order: Order,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let sym = order.contract.symbol
        let q = context.quote(forSymbol: sym)
        let dp = PeekStageBuilder.priceDecimals(forPrice: q.last)
        // What has not arrived is not a number: every text made of it is `—`.
        let lastPx = q.last ?? .nan
        let companyName = context.instrument(sym)?.name ?? order.contract.name ?? sym

        let isOptionOrCombo = (order.contract.kind == .option || order.isCombo)
        let combination = order.isCombo ? PeekCombination(order, context: context) : nil
        let mult = order.priceMultiplier
        let isBuy = (order.side == .buy)
        let sideWord = order.side.label
        let orderTone: PeekRailTone = isBuy ? .up : .down
        let remainingQty = order.remainingQuantity
        let typeWord = PeekPositionKinds.orderTypeWord(order)

        let stockPosition = context.positions.first {
            $0.contract.symbol == sym && $0.contract.kind != .option
        }

        let orderSchedule = context.market.schedule(of: order.contract)
        let desc = OrderDescriber.describe(
            order,
            context: OrderDescriptionContext(
                quote: q,
                now: context.clock.timestamp,
                schedule: orderSchedule,
                comboName: order.isCombo ? order.strategyName(beside: context.positions) : nil
            )
        )

        let isStopDriven = order.isTriggerHeldOrder && (order.relevantStopPrice != nil || order.relevantTriggerPrice != nil || order.relevantTrailStopPrice != nil)
        let rawPrimaryPx = PeekPositionKinds.primaryOrderPrice(order)
        let chartLevelPrice: Double? = isOptionOrCombo ? nil : rawPrimaryPx
        let priceKindWord: String = {
            if order.relevantStopPrice != nil || order.relevantTrailStopPrice != nil {
                return "stop"
            }
            if order.relevantTriggerPrice != nil {
                return "trigger"
            }
            return "limit"
        }()

        // Waiting direction: a buy limit or sell stop waits for a lower price (`waitsForLower == true`);
        // a sell limit or buy stop waits for a higher price (`waitsForLower == false`).
        let waitsForLower = (isBuy != isStopDriven)

        // Placement timestamp when placed in Keel during this session (or supplied in `orderPlacedAtById`);
        // IB-reported startup open orders carry no placement timestamp (`GATEWAY-FACTS.md` §Real orders, `T23`).
        let knownPlacedAt = context.orderPlacedAtById[order.id]
        let b5 = context.fiveMinuteBars(for: sym)

        let closest = PeekClosestPrice.of(
            order, placedAt: knownPlacedAt, waitsForLower: waitsForLower, fiveMinuteBars: b5, dailyBars: context.dailyBars(sym),
            last: q.last, now: context.clock.timestamp, schedule: orderSchedule
        )

        // Remaining active minutes today (`Can still fill today` meter)
        let tradeDate = context.clock.tradeDate
        let domainCov = orderSchedule.coverage(
            for: desc.hoursChoice,
            tradeDate: tradeDate,
            now: context.clock.timestamp
        )
        let coveredSegs = domainCov.segments.filter(\.isCovered)
        let totalWorkMinutes = coveredSegs.reduce(0.0) { $0 + $1.hoursLong * 60.0 }
        let nowPos = domainCov.nowPosition
        let isCurrentlyInCoveredWindow: Bool = {
            guard let nowPos else { return false }
            return coveredSegs.contains { nowPos >= $0.from && nowPos < $0.to }
        }()
        let lastCoveredEndMinute: Int = coveredSegs.last?.endMinute ?? 960
        let remainingMinutesToday: Int = {
            guard isCurrentlyInCoveredWindow else { return 0 }
            // From the evening before, and from a weekend, it is longer than the rest of this day.
            return max(0, Int(tradeDate.easternDate(minuteOfDay: lastCoveredEndMinute).timeIntervalSince(context.clock.timestamp) / 60))
        }()
        let workPercent = totalWorkMinutes > 0
            ? (Double(remainingMinutesToday) / totalWorkMinutes) * 100.0
            : 0.0

        // Position after fill
        let fillRefPx = rawPrimaryPx ?? lastPx
        let afterFill = OrderEstimates.position(
            held: stockPosition?.quantity ?? 0, averagePrice: stockPosition?.averagePrice ?? 0, side: order.side,
            quantity: remainingQty, price: fillRefPx
        )
        let sharesAfterFill: Decimal = isOptionOrCombo ? 0 : afterFill.quantity
        let avgAfterFill: Double = isOptionOrCombo ? fillRefPx : sharesAfterFill == 0 ? .nan : afterFill.averagePrice

        // Stage levels & markers
        var levels: [PeekStageLevelSpec] = [
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.price(lastPx),
                tone: .last,
                label: "Last",
                line2: context.timeOfLast(q)
            )
        ]

        let range = context.selectedRange
        let series = context.series(for: sym, range: range)

        if let px = chartLevelPrice {
            let orderSpan: PeekLevelTimeSpan? = knownPlacedAt.map {
                PeekLevelTimeSpan(from: PeekStageMoment(timestamp: $0), to: nil)
            }
            levels.append(
                PeekStageLevelSpec(
                    id: "order",
                    price: px,
                    priceText: KeelFormat.price(px),
                    tone: orderTone,
                    label: "\(sideWord) \(typeWord) \u{00D7} \(KeelFormat.quantity(order.totalQuantity))",
                    line2: "\(PeekStageBuilder.awayText(price: px, from: lastPx)) \u{00B7} \(PeekPositionKinds.lowercaseFirst(desc.state))",
                    line3: closest.map { "closest \($0.distance(from: px))" },
                    span: orderSpan
                )
            )
        }
        if let pos = stockPosition {
            levels.append(
                PeekStageLevelSpec(
                    id: "avg",
                    price: pos.averagePrice,
                    priceText: KeelFormat.price(pos.averagePrice, isOption: pos.contract.kind == .option),
                    tone: .avg,
                    label: "Average cost",
                    line2: "\(PeekStageBuilder.awayText(price: pos.averagePrice, from: lastPx)) \u{00B7} held \(KeelFormat.quantity(pos.quantity))"
                )
            )
        }

        var markers: [PeekStageMarkerSpec] = []
        if let placedDate = knownPlacedAt {
            let pWall = EasternWallTime(date: placedDate)
            let isInSeries = series.bars.first.map { first in
                range.isDailyBars
                    ? pWall.calendarDate >= PeekStageBuilder.calendarDate(of: first)
                    : placedDate >= first.timestamp
            } ?? false
            if isInSeries {
                let pxThen = context.price(sym, at: placedDate) ?? .nan
                let dayTag = (pWall.calendarDate == context.clock.calendarDate) ? "today" : pWall.calendarDate.shortLabel
                markers.append(
                    PeekStageMarkerSpec(
                        id: "mk-placed",
                        moment: PeekStageMoment(timestamp: placedDate),
                        price: pxThen,
                        tone: .plain,
                        label: "Placed \(KeelFormat.timeOfDay(minute: pWall.minuteOfDay))",
                        dayLabel: "Placed \(dayTag)"
                    )
                )
            }
        }
        if range == .oneDay, chartLevelPrice != nil, let closest, !closest.isDaily {
            markers.append(
                PeekStageMarkerSpec(
                    id: "mk-closest",
                    moment: PeekStageMoment(timestamp: closest.moment),
                    price: closest.price,
                    tone: .accent,
                    label: "Closest \(KeelFormat.timeOfDay(minute: EasternWallTime(date: closest.moment).minuteOfDay))"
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

        // Overview 6 facts
        let marketSidePx: Double = isStopDriven ? lastPx : ((isBuy ? q.ask : q.bid) ?? .nan)
        let marketSideWord = isStopDriven ? "Last" : (isBuy ? "Ask" : "Bid")
        let notionalCost = fillRefPx * Double(remainingQty) * Double(mult)

        let placedDisplayValue: String
        let placedTone: PeekSemanticTone
        let placedTip: String
        if let placedDate = knownPlacedAt {
            placedDisplayValue = placedWords(placedDate, today: context.clock.calendarDate)
            placedTone = .plain
            placedTip = "IB order id \(order.orderId)"
        } else {
            placedDisplayValue = "Not in the record"
            placedTone = .muted
            placedTip = "IB order id \(order.orderId) \u{00B7} IBKR reports open orders without the time they were placed"
        }

        let firstFact: PeekFactRowViewModel
        if let px = chartLevelPrice {
            firstFact = PeekStageBuilder.textFact(
                id: "f-dist",
                label: "\(marketSideWord) \(waitsForLower ? "above" : "below") the \(priceKindWord)",
                value: KeelFormat.priceDistance(abs(marketSidePx - px), near: marketSidePx),
                tooltip: "\(marketSideWord) \(KeelFormat.price(marketSidePx)) at \(context.clock.formattedTime); it can \(isStopDriven ? "trigger" : "fill") once the \(marketSideWord.lowercased()) reaches \(KeelFormat.price(px))"
            )
        } else {
            let val = isOptionOrCombo
                ? (rawPrimaryPx.map { order.isCombo ? KeelFormat.priceDistance($0) : KeelFormat.price($0, isOption: true) } ?? "Market")
                : KeelFormat.price(marketSidePx)
            firstFact = PeekStageBuilder.textFact(
                id: "f-pxnow",
                label: isOptionOrCombo ? "Price" : "Price now",
                value: val,
                tooltip: order.isCombo ? nil : isOptionOrCombo ? "The order\u{2019}s price for the option" : "A market order fills at the price there is"
            )
        }

        let sixthFact: PeekFactRowViewModel
        if isOptionOrCombo {
            sixthFact = PeekStageBuilder.textFact(
                id: "f-filled",
                label: "Filled",
                value: context.localizer.format("peek.fact.o.filledOf", KeelFormat.quantity(order.filledQuantity), KeelFormat.quantity(order.totalQuantity))
            )
        } else {
            sixthFact = PeekStageBuilder.textFact(
                id: "f-after",
                label: "After a fill",
                value: sharesAfterFill == 0
                    ? "flat"
                    : "\(KeelFormat.quantity(sharesAfterFill)) @ \(KeelFormat.price(avgAfterFill))",
                tooltip: "The position and its average cost if all \(KeelFormat.quantity(remainingQty)) fill at \(KeelFormat.price(fillRefPx, isOption: order.contract.kind == .option))"
            )
        }

        let waiting = order.waitingReason(now: context.clock.timestamp, schedule: orderSchedule)
        // An order that waits for its auction, its time or its conditions does not work, though its hours are open (`REH-O22`).
        let statusSentence = waiting?.isHeldInItsHours == true
            ? OrderDescriber.timing(of: OrderTicketViewModel.draft(for: order), schedule: orderSchedule, now: context.clock.timestamp).sentence
            : orderSchedule.statusSentence(choice: desc.hoursChoice, tif: order.tif, now: context.clock.timestamp)
        let isHeld = waiting?.isHeldInItsHours == true
        let facts = [
            firstFact,
            PeekStageBuilder.textFact(id: "f-placed", label: "Placed", value: placedDisplayValue, tone: placedTone, tooltip: placedTip),
            PeekStageBuilder.textFact(
                id: "f-hours",
                label: "Trading hours",
                value: desc.hoursText,
                mark: desc.hoursMark.isEmpty ? nil : TradingPhrases(localizer: context.localizer, now: context.clock.timestamp).hoursMark(desc.hoursMark),
                tooltip: desc.hoursChoice.hint
            ),
            PeekStageBuilder.meterFact(
                id: "f-left",
                label: "Can still fill today",
                valueText: remainingMinutesToday > 0 && !isHeld ? formatRemainingDuration(minutes: remainingMinutesToday) : "Not now",
                percent: isHeld ? 0 : workPercent,
                tooltip: isHeld ? statusSentence : remainingMinutesToday > 0
                    ? "Its hours end at \(KeelFormat.timeOfDay(minute: lastCoveredEndMinute)) ET on this trade date"
                    : "Outside its trading hours now"
            ),
            PeekStageBuilder.textFact(
                id: "f-cost",
                label: isBuy
                    ? (rawPrimaryPx != nil ? "Cost at the \(priceKindWord)" : "Cost at the last")
                    : (rawPrimaryPx != nil ? "Proceeds at the \(priceKindWord)" : "Proceeds at the last"),
                value: KeelFormat.decimal(notionalCost, decimals: 2)
            ),
            sixthFact
        ]
        let overviewFacts = PeekStageBuilder.placeFactTooltips(
            combination.map { $0.overview(price: firstFact, others: [sixthFact] + facts.dropFirst().dropLast()) } ?? facts
        )

        // An order that waits for its hours works on the day of its next ones.
        let workingDay = OrderDescriber.waitsForItsHours(order.status)
            ? orderSchedule.workingDay(for: desc.hoursChoice, from: context.clock.timestamp) : orderSchedule.tradeDate(at: context.clock.timestamp)

        // Details groups (incl. `QP.coverage` bar for stock/ETF orders and `T23` waiting reason / stop-gap warning)
        let coverageBar: PeekCoverageBarViewModel? = (order.contract.kind == .option)
            ? nil
            : PeekStageBuilder.buildCoverageBar(
                choice: desc.hoursChoice,
                tif: order.tif,
                schedule: orderSchedule,
                clock: context.clock,
                tradeDate: workingDay
            )
        let groups = OrderGroup.group(context.openOrders, now: context.clock.timestamp)
        let stopGap = groups
            .flatMap(\.members)
            .first(where: { $0.order.id == order.id })?
            .stopGapWarning

        var orderDetailRows: [PeekFactRowViewModel] = [
            PeekStageBuilder.sentenceFact(id: "do-sent", text: context.orderSentence(order, quote: q, schedule: orderSchedule)),
            PeekStageBuilder.textFact(id: "do-id", label: "IB order id", value: order.orderId > 0 ? String(order.orderId) : "Not yet"),
            PeekStageBuilder.textFact(id: "do-placed", label: "Placed", value: placedDisplayValue, tone: placedTone),
            PeekStageBuilder.textFact(id: "do-tif", label: "Time in force", value: TradingPhrases.timeInForceLabel(of: order, schedule: orderSchedule, now: context.clock.timestamp), tooltip: order.tif.note(workingOn: workingDay, seenFrom: context.clock.timestamp)),
            PeekStageBuilder.textFact(id: "do-state", label: "State", value: desc.state, tooltip: desc.stateNote)
        ]
        if let combination { orderDetailRows.insert(contentsOf: combination.legRows, at: 1) }
        let isForeign = !order.isPlacedByKeel(clientId: context.ownClientId)
        // An order of TWS never gets a number of the interface.
        if isForeign, order.orderId == 0 { orderDetailRows.removeAll { $0.id == "do-id" } }
        if let notice = context.orderNotices[order.id], !notice.repeatsWhat(order, waitsForAt: context.clock.timestamp) {
            // IBKR's words stay as they came, in every language.
            orderDetailRows.append(PeekStageBuilder.sentenceFact(
                id: "do-notice", text: context.localizer.format("notifications.order.ibkrSaid", notice.message)
            ))
        }
        if let cap = order.priceCapSentence {
            orderDetailRows.append(PeekStageBuilder.sentenceFact(id: "do-cap", text: cap, tone: .warn))
        }
        if let waiting {
            orderDetailRows.append(
                PeekStageBuilder.sentenceFact(id: "do-wait", text: waiting.text, tone: .muted)
            )
        }
        if let stopGap {
            orderDetailRows.append(
                PeekStageBuilder.sentenceFact(id: "do-gap", text: stopGap.text, tone: .warn)
            )
        }
        if isForeign {
            orderDetailRows.append(
                PeekStageBuilder.sentenceFact(
                    id: "do-foreign",
                    text: Self.placedElsewhere,
                    tone: .muted
                )
            )
        }

        // An option is compared with its own market, never with that of its stock (A104).
        let isOption = order.contract.kind == .option
        let own = isOption ? context.market.optionQuote(order.contract).value : q
        var againstRows: [PeekFactRowViewModel] = combination?.againstRows ?? [
            PeekStageBuilder.textFact(id: "da-last", label: "Last", value: KeelFormat.price(own?.last, isOption: isOption)),
            PeekStageBuilder.textFact(id: "da-ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.price(own?.bid, isOption: isOption)) \u{00D7} \(KeelFormat.price(own?.ask, isOption: isOption))")
        ]
        if let px = chartLevelPrice {
            againstRows.append(
                PeekStageBuilder.textFact(
                    id: "da-from",
                    label: "From the last price",
                    value: KeelFormat.priceDistance(abs(px - lastPx), near: lastPx),
                    note: PeekStageBuilder.awayText(price: px, from: lastPx),
                    isWide: true
                )
            )
            if let closest {
                let wall = EasternWallTime(date: closest.moment)
                let when = closest.isDaily ? "on \(wall.calendarDate.shortLabel)" : "at \(KeelFormat.timeOfDay(minute: wall.minuteOfDay))"
                againstRows.append(
                    PeekStageBuilder.textFact(
                        id: "da-near",
                        label: "Closest since placed",
                        value: KeelFormat.price(closest.price),
                        note: "\(closest.distance(from: px)) the \(priceKindWord), \(when)",
                        isWide: true
                    )
                )
            }
        }
        if combination == nil { againstRows.append(
            PeekStageBuilder.rangeFact(
                id: "da-reg",
                label: "Regular range",
                low: own?.low ?? .nan,
                high: own?.high ?? .nan,
                at: own?.last ?? .nan,
                decimals: dp,
                tooltip: "High and low of the Regular session; the dot is the last price",
                isWide: true
            )
        ) }

        var ifFillsRows: [PeekFactRowViewModel] = []
        if !isOptionOrCombo {
            ifFillsRows.append(PeekStageBuilder.textFact(id: "dif-pos", label: "Position", value: "\(KeelFormat.quantity(sharesAfterFill)) shares"))
            ifFillsRows.append(PeekStageBuilder.textFact(id: "dif-avg", label: "Average cost", value: KeelFormat.price(avgAfterFill)))
        }
        ifFillsRows.append(
            PeekStageBuilder.textFact(
                id: "dif-cost",
                label: isBuy ? "Cost" : "Proceeds",
                value: KeelFormat.decimal(notionalCost, decimals: 2)
            )
        )
        if !isOptionOrCombo {
            // The same estimate as in the order window, for what is still to fill.
            let commission = OrderEstimates.stockCommission(shares: remainingQty.wholeShares, price: fillRefPx, side: order.side)
            ifFillsRows.append(
                PeekStageBuilder.textFact(
                    id: "dif-comm",
                    label: "Commission, Keel est.",
                    value: commission == .none
                        ? KeelFormat.emDash
                        : "\(KeelFormat.decimal(commission.low, decimals: 2)) \u{2013} \(KeelFormat.decimal(commission.high, decimals: 2))"
                )
            )
        }

        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(id: "g-order", title: "Order", rows: orderDetailRows),
            PeekDetailGroupViewModel(
                id: "g-hours",
                title: "Trading hours",
                trailingNote: desc.hoursChoice.label,
                coverageBar: coverageBar,
                rows: [
                    PeekStageBuilder.sentenceFact(id: "dh-status", text: statusSentence),
                    PeekStageBuilder.sentenceFact(
                        id: "dh-work",
                        text: "IBKR keeps a working order in its trading hours: cancel it and place a new order to change them.",
                        tone: .muted
                    )
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-against",
                title: "Against the market",
                trailingNote: "at \(context.clock.formattedTime)",
                rows: againstRows
            ),
            PeekDetailGroupViewModel(id: "g-iffills", title: "If it fills", rows: ifFillsRows)
        ]

        let tabs: [PeekTabId] = [.overview, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: range))

        // The head names the contract, as that of an option position does; the price beside it then has the name of its stock.
        let contractTitle = isOption ? order.contract.displayLabel : sym
        let ansPriceSuffix = rawPrimaryPx.map { " @ \(order.isCombo ? KeelFormat.priceDistance($0) : KeelFormat.price($0, isOption: isOption))" } ?? ""
        let head = context.makeHead(
            eyebrowBold: contractTitle,
            eyebrowMuted: combination?.name ?? companyName,
            answerValue: "\(sideWord) \(KeelFormat.quantity(order.totalQuantity))\(ansPriceSuffix)",
            answerTone: .plain,
            answerWord: typeWord,
            pillText: desc.state,
            pillTone: .accent,
            sentence: "\(waiting.flatMap { $0.isHeldInItsHours ? "\($0.text.dropLast()) \u{00B7} " : nil } ?? "")\(TradingPhrases.timeInForceLabel(of: order, schedule: orderSchedule, now: context.clock.timestamp)) \u{00B7} \(desc.hoursText) \u{00B7} \(KeelFormat.quantity(order.filledQuantity)) of \(KeelFormat.quantity(order.totalQuantity)) filled",
            rightColumnMode: .quote,
            quotedSymbol: sym,
            isMutedAName: true
        )

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-modify",
                    title: "Modify\u{2026}",
                    keyCap: nil,
                    tooltip: "Change the price or the quantity in the order window",
                    tooltipAlignment: .leading,
                    action: .modifyOrder(orderId: order.id)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-cancel",
                    title: "Cancel Order\u{2026}",
                    keyCap: nil,
                    tooltip: "Ask IB to cancel it; you confirm first",
                    tooltipAlignment: .center,
                    action: .cancelOrder(orderId: order.id)
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-trade",
                    title: "Open on Trade",
                    keyCap: nil,
                    tooltip: "Open \(sym) on Trade",
                    tooltipAlignment: .center,
                    action: .openSymbolOnTrade(symbol: sym)
                )
            ],
            moreItems: []
        )

        return PeekKindPayload(
            kind: .workingOrder,
            accessibilityLabel: "Preview: \(sym), working order",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "clock",
                title: contractTitle,
                kindLabel: "Working order",
                openTooltip: "Show this order on Orders"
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
                text: order.isPlacedByKeel(clientId: context.ownClientId)
                    ? "After Cancel Order\u{2026}, it may still fill until IB confirms the cancel." : Self.placedElsewhere,
                iconName: "info"
            ),
            openReturnAction: .showOrderInPortfolio(orderId: order.id, symbol: sym)
        )
    }

    private static let placedElsewhere = "Placed in another app. Keel can only cancel it with Cancel All."

    /// Where fills and ended orders come from.
    private static let todaysSource = "IBKR"

    // MARK: - Kind 5 (`QK5`): Execution Fill (`PANEL.md` §3.2 row 5, `fill.js`)

    /// `Today 10:56 AM`, `Dec 21 3:59 PM`.
    private static func placedWords(_ date: Date, today: TradeDate) -> String {
        let moment = EasternWallTime(date: date)
        return "\(moment.calendarDate == today ? "Today" : moment.calendarDate.shortLabel) \(KeelFormat.timeOfDay(minute: moment.minuteOfDay))"
    }

    internal static func buildFill(
        execution: OrderExecution,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let isOption = (execution.contract.kind == .option)
        let sym = execution.contract.symbol
        let fillName = isOption ? execution.contract.displayLabel : sym
        let q = context.quote(forSymbol: sym)
        let lastPx = q.last ?? .nan
        let dp = PeekStageBuilder.priceDecimals(forPrice: lastPx.isFinite ? lastPx : execution.price)
        let inst = context.instrument(sym)
        let companyName = isOption ? fillName : (inst?.name ?? execution.contract.name ?? sym)

        let matchingPos: Position? = isOption
            ? context.positions.first(where: { $0.contract.kind == .option && $0.contract.id == execution.contract.id })
            : context.positions.first(where: { $0.contract.kind != .option && $0.contract.symbol == sym })

        let mult = isOption ? execution.contract.multiplier : 1
        let isSold = (execution.side == .sell)
        let verb = isSold ? "Sold" : "Bought"

        let fillWall = EasternWallTime(date: execution.timestamp)
        let fillMinute = fillWall.minuteOfDay
        let isFillToday = fillWall.calendarDate == context.clock.calendarDate
        let tradeDateObj = context.clock.schedule.tradeDate(at: execution.timestamp)
        let isPastTradeDate = (tradeDateObj != context.clock.tradeDate)
        let whenText = KeelFormat.timeOfDay(minute: fillMinute)

        let sessionKind = execution.sessionKind ?? context.clock.schedule.session(at: execution.timestamp)
        let sessionLabel = PeekClockSnapshot.displayLabel(for: sessionKind)
        let segForSession = context.clock.schedule
            .coverage(for: .regular, tradeDate: tradeDateObj, now: execution.timestamp)
            .segments
            .first(where: { $0.kind == sessionKind })
        let sessionTip: String = if let segForSession {
            "\(sessionLabel) session, \(segForSession.startLabel) to \(segForSession.endLabel) ET"
        } else {
            "\(sessionLabel) session"
        }

        let commission = execution.commission ?? .nan
        let gross = execution.price * Double(execution.quantity) * Double(mult)
        let net = isSold ? (gross - commission) : (gross + commission)

        // Position held before & after this fill (`fill.js` lines 22-24)
        let laterSignedDelta: Decimal = context.executions
            .filter { other in
                other.contract.id == execution.contract.id && other.timestamp > execution.timestamp
            }
            .reduce(Decimal.zero) { acc, other in
                acc + ((other.side == .sell) ? -other.quantity : other.quantity)
            }
        let heldNow = matchingPos?.quantity ?? 0
        let heldAfter = heldNow - laterSignedDelta
        let heldBefore = heldAfter + (isSold ? execution.quantity : -execution.quantity)
        let afterUnit = isOption ? (abs(heldAfter) == 1 ? " contract" : " contracts") : " shares"
        let beforeUnit = isOption ? (abs(heldBefore) == 1 ? " contract" : " contracts") : " shares"

        // 5-minute bars of the fill's own trade date (`past: true` on `1D` when from an earlier trade date)
        let fillBar5 = context.intradayBars(sym, on: tradeDateObj).last { $0.timestamp <= execution.timestamp }
        let bar5WallMinute = fillBar5.map { EasternWallTime(date: $0.timestamp).minuteOfDay } ?? fillMinute

        let markerPrice = isOption
            ? (context.price(sym, at: execution.timestamp) ?? .nan)
            : execution.price

        let range = context.selectedRange
        var levels: [PeekStageLevelSpec] = []
        if !isOption {
            levels.append(
                PeekStageLevelSpec(
                    id: "fill",
                    price: execution.price,
                    priceText: KeelFormat.price(execution.price, isOption: isOption),
                    tone: isSold ? .down : .up,
                    label: "\(verb) \u{00D7} \(KeelFormat.quantity(execution.quantity))",
                    line2: "\(PeekStageBuilder.awayText(price: execution.price, from: lastPx)) \u{00B7} \(execution.venue)",
                    span: PeekLevelTimeSpan(from: PeekStageMoment(timestamp: execution.timestamp), to: nil)
                )
            )
        }
        let lastLine2Prefix = isOption ? "\(sym) \u{00B7} " : ""
        let lastLine2Time = (isPastTradeDate && range == .oneDay)
            ? "today \(context.clock.formattedTime)"
            : context.timeOfLast(q)
        levels.append(
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.price(lastPx),
                tone: .last,
                label: "Last",
                line2: "\(lastLine2Prefix)\(lastLine2Time)"
            )
        )
        if let pos = matchingPos, !isOption {
            levels.append(
                PeekStageLevelSpec(
                    id: "avg",
                    price: pos.averagePrice,
                    priceText: KeelFormat.price(pos.averagePrice, isOption: pos.contract.kind == .option),
                    tone: .avg,
                    label: "Average cost",
                    line2: "\(PeekStageBuilder.awayText(price: pos.averagePrice, from: lastPx)) \u{00B7} held \(KeelFormat.quantity(heldNow))"
                )
            )
        }

        let dayShortWord = isFillToday ? "today" : fillWall.calendarDate.shortLabel
        let markers: [PeekStageMarkerSpec] = [
            PeekStageMarkerSpec(
                id: "mk-fill",
                moment: PeekStageMoment(timestamp: execution.timestamp),
                price: markerPrice,
                tone: isSold ? .down : .up,
                label: "\(verb) \(whenText)",
                dayLabel: "\(verb) \(dayShortWord)"
            )
        ]

        let rawSeries = (range == .oneDay && isPastTradeDate)
            ? context.pastDaySeries(for: sym, on: tradeDateObj)
            : context.series(for: sym, range: range)
        let stage = PeekStageBuilder.buildPriceStage(
            bars: rawSeries.bars,
            range: range,
            mode: rawSeries.mode,
            interval: rawSeries.interval,
            levels: levels,
            markers: markers,
            isPastTradeDate: (range == .oneDay && isPastTradeDate),
            statusText: rawSeries.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: dp,
            clock: context.clock.shownClock
        )

        // Overview 6 facts
        let realizedFact: PeekFactRowViewModel
        if let realized = execution.realizedPnL {
            let tip = (matchingPos != nil && !isOption)
                ? "Against the average cost \(KeelFormat.price(matchingPos?.averagePrice, isOption: isOption)), after commission"
                : "Against the average cost, after commission"
            realizedFact = PeekStageBuilder.signedFact(
                id: "f-real",
                label: "Realized",
                value: realized,
                decimals: 2,
                riseAndFall: context.riseAndFall,
                tooltip: tip
            )
        } else {
            realizedFact = PeekStageBuilder.textFact(
                id: "f-real",
                label: "Realized",
                value: "None: it opened",
                tone: .muted
            )
        }

        let sixthFact: PeekFactRowViewModel
        if isOption {
            sixthFact = PeekStageBuilder.textFact(
                id: "f-undthen",
                label: "\(sym) then",
                value: KeelFormat.price(markerPrice, isOption: isOption),
                tooltip: "The underlying\u{2019}s price at \(whenText)"
            )
        } else if !isPastTradeDate {
            sixthFact = PeekStageBuilder.rangeFact(
                id: "f-range",
                label: "Regular range",
                low: q.low ?? .nan,
                high: q.high ?? .nan,
                at: execution.price,
                decimals: dp,
                tooltip: "The dot is the fill, \(KeelFormat.price(execution.price, isOption: isOption)), not the last"
            )
        } else {
            let barLo = fillBar5?.low ?? .nan
            let barHi = fillBar5?.high ?? .nan
            sixthFact = PeekStageBuilder.rangeFact(
                id: "f-bar5",
                label: "Its 5-minute bar",
                low: barLo,
                high: barHi,
                at: execution.price,
                decimals: dp,
                tooltip: "Low and high of the bar from \(KeelFormat.timeOfDay(minute: bar5WallMinute)); the dot is the fill"
            )
        }

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            realizedFact,
            PeekStageBuilder.textFact(
                id: "f-net",
                label: isSold ? "Net proceeds" : "Net cost",
                value: KeelFormat.decimal(net, decimals: 2),
                tooltip: "\(KeelFormat.decimal(gross, decimals: 2))\(isSold ? " less " : " plus ")commission \(KeelFormat.decimal(commission, decimals: 2))"
            ),
            PeekStageBuilder.textFact(id: "f-venue", label: "Venue", value: execution.venue),
            PeekStageBuilder.textFact(id: "f-comm", label: "Commission", value: KeelFormat.decimal(commission, decimals: 2)),
            PeekStageBuilder.textFact(id: "f-sess", label: "Session", value: sessionLabel, tooltip: sessionTip),
            sixthFact
        ])

        // Details groups
        let barLo = fillBar5?.low ?? .nan
        let barHi = fillBar5?.high ?? .nan
        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(
                id: "g-fill",
                title: "Fill",
                rows: [
                    PeekStageBuilder.textFact(id: "df-side", label: "Side", value: verb),
                    PeekStageBuilder.textFact(
                        id: "df-qty",
                        label: "Quantity",
                        value: "\(KeelFormat.quantity(execution.quantity))\(isOption ? (execution.quantity == 1 ? " contract" : " contracts") : " shares")"
                    ),
                    PeekStageBuilder.textFact(id: "df-px", label: "Price", value: KeelFormat.price(execution.price, isOption: isOption)),
                    PeekStageBuilder.textFact(id: "df-time", label: "Time", value: "\(fillWall.calendarDate.label), \(whenText) ET"),
                    PeekStageBuilder.textFact(
                        id: "df-quote",
                        label: "Quote at fill time",
                        value: context.fillQuotes[execution.id].map {
                            "\(KeelFormat.price($0.bid, isOption: isOption)) / \(KeelFormat.price($0.ask, isOption: isOption))"
                        } ?? "\u{2014}",
                        tooltip: "Quote at fill time (to the second): bid / ask, from IB\u{2019}s historical ticks"
                    ),
                    PeekStageBuilder.textFact(id: "df-gross", label: isSold ? "Proceeds" : "Cost", value: KeelFormat.decimal(gross, decimals: 2)),
                    PeekStageBuilder.textFact(id: "df-net", label: isSold ? "Net of commission" : "With commission", value: KeelFormat.decimal(net, decimals: 2)),
                    PeekStageBuilder.textFact(id: "df-venue", label: "Venue", value: execution.venue),
                    PeekStageBuilder.textFact(id: "df-sess", label: "Session", value: sessionLabel, tooltip: sessionTip),
                    PeekStageBuilder.rangeFact(
                        id: "df-bar5",
                        label: "Its 5-minute bar\(isOption ? " of \(sym)" : ""), from \(KeelFormat.timeOfDay(minute: bar5WallMinute))",
                        low: barLo,
                        high: barHi,
                        at: markerPrice,
                        decimals: dp,
                        tooltip: "Low and high of that bar; the dot is the \(isOption ? "underlying at the fill" : "fill")",
                        isWide: true
                    )
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-pos",
                title: "Position",
                trailingNote: "at \(context.clock.formattedTime)",
                rows: [
                    PeekStageBuilder.textFact(id: "dp-before", label: "Held before", value: "\(KeelFormat.quantity(heldBefore))\(beforeUnit)"),
                    PeekStageBuilder.textFact(id: "dp-after", label: "Held after", value: "\(KeelFormat.quantity(heldAfter))\(afterUnit)"),
                    PeekStageBuilder.textFact(
                        id: "dp-avg",
                        label: "Average cost",
                        value: matchingPos.map { KeelFormat.price($0.averagePrice, isOption: isOption) } ?? "None held"
                    ),
                    execution.realizedPnL.map {
                        PeekStageBuilder.signedFact(id: "dp-real", label: "Realized on this fill", value: $0, decimals: 2, riseAndFall: context.riseAndFall)
                    } ?? PeekStageBuilder.textFact(id: "dp-real", label: "Realized on this fill", value: "None")
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-record",
                title: "Record",
                rows: [
                    PeekStageBuilder.chipFact(id: "dr-src", label: "Source", text: todaysSource, tone: .plain, iconName: "info"),
                    PeekStageBuilder.textFact(id: "dr-td", label: "Trade date", value: tradeDateObj.label),
                    PeekStageBuilder.sentenceFact(id: "dr-note", text: context.localizer.string("portfolio.filledTip"), tone: .muted)
                ]
            )
        ]

        let tabs: [PeekTabId] = [.overview, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: range))

        // Relative minute within `fillTD` for Replay jump (handles evening fills before midnight cleanly)
        let replayRelativeMinute = fillWall.calendarDate.calendarDays(from: tradeDateObj) * 1_440 + fillMinute
        let replayAction = PeekCommandAction.replayMoment(
            tradeDate: tradeDateObj,
            relativeMinuteET: replayRelativeMinute,
            symbol: sym
        )
        // An order that has ended is found among those of the day; a filled one has no row but its fills.
        let matchedOrderId = context.openOrders.first { $0.isOrder(of: execution) }?.id
            ?? context.completedOrders.first { $0.outcome != .filled && $0.order.isOrder(of: execution) }?.order.id

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-replay",
                    title: "Replay This Moment",
                    keyCap: nil,
                    tooltip: "Replay \(sym) on Trade from \(whenText)",
                    tooltipAlignment: .leading,
                    action: replayAction
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-again",
                    title: isSold ? "Sell Again\u{2026}" : "Buy Again\u{2026}",
                    keyCap: isSold ? "S" : "B",
                    tooltip: isOption
                        ? "Open the \(sym) option chain to \(isSold ? "sell" : "buy") it again"
                        : "\(isSold ? "Sell " : "Buy ")\(fillName) in the order window",
                    tooltipAlignment: .center,
                    action: .buyOrSellFillAgain(
                        symbol: sym,
                        side: execution.side,
                        quantity: execution.quantity.wholeShares,
                        optionContract: isOption ? execution.contract : nil
                    )
                ),
                PeekCommandButtonViewModel(
                    id: "cmd-order",
                    title: "Show Order",
                    keyCap: nil,
                    tooltip: "Show the order this fill belongs to",
                    tooltipAlignment: .center,
                    action: .showOrderInPortfolio(orderId: matchedOrderId, symbol: sym)
                )
            ],
            moreItems: []
        )

        let avgSuffix = (matchingPos != nil && heldAfter != 0)
            ? ", average cost \(KeelFormat.price(matchingPos?.averagePrice, isOption: isOption))."
            : "."
        let footText = "This \(isSold ? "sale" : "buy") left \(KeelFormat.quantity(heldAfter)) \(fillName) held\(avgSuffix)"

        let wordTime: String
        if context.localizer.clock.isDefault {
            wordTime = isFillToday ? whenText : "\(fillWall.calendarDate.shortLabel) \(whenText)"
        } else if isFillToday {
            wordTime = context.localizer.formattedTime(of: execution.timestamp, relativeTo: context.clock.tradeDate)
        } else {
            let localNowYear = context.localizer.clock.wallTime(of: context.clock.timestamp).date.year
            wordTime = context.localizer.formattedDateAndTime(
                of: execution.timestamp,
                includeWeekday: false,
                includeZone: false,
                relativeToYear: localNowYear
            )
        }
        let sayPrefix = execution.realizedPnL.map { "Realized \(KeelFormat.signed($0, decimals: 2)) \u{00B7} " } ?? ""
        // Kind 5 explicitly omits any pill so the answer line stays within the 368 pt width budget (`PANEL.md` §W.5 & §3.2 row 5).
        let head = context.makeHead(
            eyebrowBold: sym,
            eyebrowMuted: isOption ? context.contractWithoutSymbol(execution.contract) : companyName,
            answerValue: "\(verb) \(KeelFormat.quantity(execution.quantity)) @ \(KeelFormat.price(execution.price, isOption: isOption))",
            answerTone: .plain,
            answerWord: wordTime,
            pillText: nil,
            sentence: "\(sayPrefix)\(execution.venue) \u{00B7} commission \(KeelFormat.decimal(commission, decimals: 2))",
            rightColumnMode: .quote,
            quotedSymbol: sym,
            isMutedAName: true
        )

        return PeekKindPayload(
            kind: .fill,
            accessibilityLabel: "Preview: \(fillName), fill",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "check",
                title: fillName,
                kindLabel: "Fill",
                openTooltip: "Replay this moment on Trade"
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
            footer: PeekFooterViewModel(isVisible: true, text: footText, iconName: "info"),
            openReturnAction: replayAction
        )
    }

    // MARK: - Kind 6 (`QK6`): Cancelled Order (`PANEL.md` §3.2 row 6, `cancelled.js`, `T23`)

    internal static func buildCancelledOrder(
        completed: CompletedOrder,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let ord = completed.order
        let sym = ord.contract.symbol
        let q = context.quote(forSymbol: sym)
        let dp = PeekStageBuilder.priceDecimals(forPrice: q.last)
        let lastPx = q.last ?? .nan
        let companyName = context.instrument(sym)?.name ?? ord.contract.name ?? sym
        // The price of an option or of a combination is no level of the stock and has no distance from its price.
        let isOptionOrCombo = ord.contract.kind == .option || ord.isCombo
        let combination = ord.isCombo ? PeekCombination(ord, context: context) : nil
        let mult = ord.isCombo ? (ord.comboLegs.lazy.compactMap { $0.contract?.option?.multiplier }.first ?? 100) : ord.contract.multiplier
        let traded = ord.isCombo
            ? "\(sym) \(TradingPhrases(localizer: context.localizer, now: context.clock.timestamp).comboName(ord.strategyName))"
            : ord.contract.displayLabel
        let heldPos = ord.isCombo ? nil : context.positions.first {
            isOptionOrCombo ? $0.contract.id == ord.contract.id : $0.contract.symbol == sym && $0.contract.kind != .option
        }
        func units(_ count: Decimal) -> String {
            guard !ord.isCombo else { return KeelFormat.quantity(count) }
            return "\(KeelFormat.quantity(count)) \(isOptionOrCombo ? (abs(count) == 1 ? "contract" : "contracts") : "shares")"
        }

        let endTimestamp = completed.completedAt ?? context.clock.timestamp
        let endWall = EasternWallTime(date: endTimestamp)
        let cancelMinute = endWall.minuteOfDay
        let cancelMoment = PeekStageMoment(timestamp: endTimestamp)
        // A rejected order never worked: it has a moment and no time before or after it.
        let isRejected = completed.outcome == .rejected
        let isCancelToday = endWall.calendarDate == context.clock.calendarDate
        let cancelTD = context.clock.schedule.tradeDate(at: endTimestamp)
        let isPast = (cancelTD != context.clock.tradeDate)
        let whenText = KeelFormat.timeOfDay(minute: cancelMinute)

        let isSell = (ord.side == .sell)
        let sideWord = ord.side.label
        let typeWord = PeekPositionKinds.orderTypeWord(ord)
        let typeTitle = typeWord.prefix(1).uppercased() + typeWord.dropFirst()
        let isStop = ord.isTriggerHeldOrder && (ord.relevantStopPrice != nil || ord.relevantTriggerPrice != nil)
        let priceKindWord = isStop ? "stop" : "limit"
        let orderPx = PeekPositionKinds.primaryOrderPrice(ord)

        // Waiting direction (`dn` in `cancelled.js`): buy limit or sell stop waited for lower (`Low`), sell limit or buy stop for higher (`High`)
        let waitedForLower = (!isSell != isStop)
        let extremeWord = waitedForLower ? "Low" : "High"
        let extremeSuperlative = waitedForLower ? "Lowest" : "Highest"

        let pxClause = PeekPositionKinds.titlePrice(ord).map { " \(KeelFormat.price($0, isOption: ord.contract.kind == .option))" } ?? ""
        let tifLabel = TradingPhrases.timeInForceLabel(of: ord, schedule: context.market.schedule(of: ord.contract), now: context.clock.timestamp)
        // The day alone in the sentence: its hour stands in the row `Time in force`.
        let tifClause = ord.tif == .gtd && tifLabel != ord.tif.label
            ? "good till \(tifLabel.dropFirst("Good till ".count).prefix { $0 != "," })" : ord.tif.label.lowercased()
        let sentence = "\(sideWord) \(KeelFormat.quantity(ord.totalQuantity)) \(traded), \(typeWord)\(pxClause), \(tifClause)."

        // The trade date begins the evening before: 8:00 PM, or Sunday 6:00 PM for a Monday.
        let tdStart = context.clock.schedule.segments(for: cancelTD).first(where: { $0.kind != .closed })?.start
            ?? EasternWallTime(date: cancelTD.easternDate(minuteOfDay: -240))
        let tdStartTimeText = KeelFormat.timeOfDay(minute: tdStart.minuteOfDay)

        let b5All = context.intradayBars(sym, on: cancelTD)
        let barsBefore = b5All.filter { $0.timestamp <= endTimestamp }
        let barsAfter = b5All.filter { $0.timestamp > endTimestamp }

        func pickExtreme(_ slice: [Bar]) -> Bar? {
            guard let first = slice.first else { return nil }
            return slice.reduce(first) { best, candidate in
                waitedForLower ? (candidate.low < best.low ? candidate : best) : (candidate.high > best.high ? candidate : best)
            }
        }
        func extremePrice(_ bar: Bar?) -> Double {
            guard let bar else { return .nan }
            return waitedForLower ? bar.low : bar.high
        }

        let nearBefore = pickExtreme(barsBefore)
        let nearAfter = pickExtreme(barsAfter)
        let pxAtCancel = context.price(sym, at: endTimestamp) ?? .nan

        func gapPhrase(_ v: Double) -> String {
            if let px = orderPx {
                return "\(KeelFormat.priceDistance(abs(px - v), near: v)) \(waitedForLower ? "above" : "below") the \(priceKindWord)"
            }
            return "at \(KeelFormat.price(v))"
        }

        let range = context.selectedRange
        let isDaily = range.isDailyBars
        let spanFrom = isDaily
            ? PeekStageMoment(date: endWall.calendarDate, minuteET: 0)
            : PeekStageMoment(date: tdStart.calendarDate, minuteET: tdStart.minuteOfDay)

        let lastL2Time = (isPast && range == .oneDay)
            ? "today \(context.clock.formattedTime)"
            : context.timeOfLast(q)
        var levels: [PeekStageLevelSpec] = [
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.price(lastPx),
                tone: .last,
                label: "Last",
                line2: lastL2Time
            )
        ]
        if let px = orderPx, !isOptionOrCombo {
            levels.append(
                PeekStageLevelSpec(
                    id: "cancel-px",
                    price: px,
                    priceText: KeelFormat.price(px, isOption: ord.contract.kind == .option),
                    tone: isSell ? .down : .up,
                    label: "\(sideWord) \(typeWord) \u{00D7} \(KeelFormat.quantity(ord.totalQuantity))",
                    line2: "\(PeekStageBuilder.awayText(price: px, from: lastPx)) \u{00B7} \(completed.endLabel.lowercased())",
                    span: isRejected ? nil : PeekLevelTimeSpan(from: spanFrom, to: cancelMoment)
                )
            )
        }

        let dayTag = isCancelToday ? "today" : endWall.calendarDate.shortLabel
        let markers: [PeekStageMarkerSpec] = [
            PeekStageMarkerSpec(
                id: "mk-cancel",
                moment: cancelMoment,
                price: pxAtCancel,
                tone: .plain,
                label: "\(completed.endLabel) \(whenText)",
                dayLabel: "\(completed.endLabel) \(dayTag)"
            )
        ]

        let rawSeries = (range == .oneDay && isPast)
            ? context.pastDaySeries(for: sym, on: cancelTD)
            : context.series(for: sym, range: range)
        let stage = PeekStageBuilder.buildPriceStage(
            bars: rawSeries.bars,
            range: range,
            mode: rawSeries.mode,
            interval: rawSeries.interval,
            levels: levels,
            markers: markers,
            isPastTradeDate: (range == .oneDay && isPast),
            cancelledStartNoteTime: orderPx != nil && !isRejected && !isOptionOrCombo ? tdStartTimeText : nil,
            statusText: rawSeries.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: dp,
            clock: context.clock.shownClock
        )

        let beforeVal = extremePrice(nearBefore)
        let beforeMin = nearBefore.map { EasternWallTime(date: $0.timestamp).minuteOfDay } ?? cancelMinute

        let afterFact: PeekFactRowViewModel
        let afterDetailFact: PeekFactRowViewModel
        if let nearAfter {
            let afterVal = extremePrice(nearAfter)
            let afterMin = EasternWallTime(date: nearAfter.timestamp).minuteOfDay
            afterFact = PeekStageBuilder.textFact(
                id: "f-after",
                label: "\(extremeWord) since \(whenText)",
                value: KeelFormat.price(afterVal),
                tooltip: isRejected ? "" : "\(extremeSuperlative) after the cancel, at \(KeelFormat.timeOfDay(minute: afterMin))"
            )
            afterDetailFact = PeekStageBuilder.textFact(
                id: "dh-after",
                label: "\(extremeWord) since the cancel",
                value: KeelFormat.price(afterVal),
                note: "\(gapPhrase(afterVal)), at \(KeelFormat.timeOfDay(minute: afterMin))",
                isWide: true
            )
        } else {
            afterFact = PeekStageBuilder.textFact(
                id: "f-after",
                label: "\(extremeWord) since \(whenText)",
                value: b5All.isEmpty ? KeelFormat.emDash : "None yet",
                tone: .muted
            )
            afterDetailFact = PeekStageBuilder.textFact(
                id: "dh-after",
                label: "\(extremeWord) since the cancel",
                value: b5All.isEmpty ? KeelFormat.emDash : "None yet",
                tone: .muted,
                isWide: true
            )
        }

        let notionalBase = orderPx ?? (isOptionOrCombo ? .nan : pxAtCancel)
        let priceText = orderPx.map { ord.isCombo ? KeelFormat.priceDistance($0) : KeelFormat.price($0, isOption: ord.contract.kind == .option) }
        let underlyingFact = PeekStageBuilder.textFact(
            id: "f-undthen", label: "\(sym) then", value: KeelFormat.price(pxAtCancel), tooltip: "The underlying\u{2019}s price at \(whenText)"
        )
        let marketFacts = isOptionOrCombo ? [
            PeekStageBuilder.textFact(id: "f-px", label: "Price", value: priceText ?? "Market", tooltip: "The order\u{2019}s price for the option"),
            PeekStageBuilder.textFact(id: "f-tif", label: "Time in force", value: tifLabel, tooltip: ord.tif.note),
            underlyingFact,
            PeekStageBuilder.textFact(
                id: "f-filled", label: "Filled",
                value: context.localizer.format("peek.fact.o.filledOf", KeelFormat.quantity(ord.filledQuantity), KeelFormat.quantity(ord.totalQuantity))
            )
        ] : [
            PeekStageBuilder.textFact(
                id: "f-pxcancel",
                label: isRejected ? "Price when rejected" : "Price at the cancel",
                value: KeelFormat.price(pxAtCancel),
                tooltip: "At \(whenText): \(gapPhrase(pxAtCancel))"
            ),
            PeekStageBuilder.textFact(id: "f-tif", label: "Time in force", value: tifLabel, tooltip: ord.tif.note),
            PeekStageBuilder.textFact(
                id: "f-before",
                label: "\(extremeWord) to \(whenText)",
                value: KeelFormat.price(beforeVal),
                tooltip: isRejected ? "" : "\(extremeSuperlative) price on this trade date, from \(tdStartTimeText) the evening before to the cancel, at \(KeelFormat.timeOfDay(minute: beforeMin)): \(gapPhrase(beforeVal))"
            ),
            afterFact
        ]
        let ownFacts = marketFacts + [
            PeekStageBuilder.textFact(
                id: "f-notional",
                label: "\(isSell ? "Proceeds at the " : "Cost at the ")\(orderPx != nil ? priceKindWord : isRejected ? "refusal" : "cancel")",
                value: KeelFormat.decimal(notionalBase * Double(ord.totalQuantity) * Double(mult), decimals: 2)
            ),
            PeekStageBuilder.textFact(
                id: "f-held",
                label: "Held now",
                value: heldPos.map { units($0.quantity) } ?? (ord.isCombo ? KeelFormat.emDash : "None"),
                tooltip: ord.isCombo ? "" : heldPos != nil ? "The \(traded) position at \(context.clock.formattedTime)" : "No \(traded) position now"
            )
        ]
        // The legs say what a combination was, as in the preview of the working order (`PRF-strategies-5`, A122): after its price and its cost.
        var shownFacts = ownFacts
        if let combination {
            let others = ownFacts.dropFirst()
            shownFacts = Array((
                ownFacts.prefix(1) + others.filter { $0.id == "f-notional" } + combination.legFacts + others.filter { $0.id != "f-notional" }
            ).prefix(6))
        }
        let overviewFacts = PeekStageBuilder.placeFactTooltips(shownFacts)

        let placedAt = context.orderPlacedAtById[ord.id]
        var orderGroupRows: [PeekFactRowViewModel] = [
            PeekStageBuilder.sentenceFact(id: "do-sent", text: sentence),
            PeekStageBuilder.textFact(id: "do-type", label: "Type", value: String(typeTitle)),
            PeekStageBuilder.textFact(id: "do-qty", label: "Quantity", value: units(ord.totalQuantity))
        ]
        if let priceText {
            orderGroupRows.append(
                PeekStageBuilder.textFact(id: "do-px", label: isStop ? "Stop" : "Limit", value: priceText)
            )
        }
        orderGroupRows.append(PeekStageBuilder.textFact(id: "do-tif", label: "Time in force", value: tifLabel, tooltip: ord.tif.note))
        if let combination { orderGroupRows.insert(contentsOf: combination.legRows, at: 1) }
        orderGroupRows.append(
            PeekStageBuilder.textFact(
                id: "do-placed",
                label: "Placed",
                value: placedAt.map { placedWords($0, today: context.clock.calendarDate) } ?? "Not in the record",
                tone: placedAt == nil ? .muted : .plain,
                tooltip: placedAt == nil ? "The record holds the cancel, not the time the order was placed" : "IB order id \(ord.orderId)",
                isWide: true
            )
        )

        // Keel's own sentence, or IBKR's words letter for letter.
        let reasonWords = completed.displayStatusText.isEmpty ? context.phrases.line("IBKR gave no reason") : context.phrases.reason(completed.displayStatusText)
        var reasonRow = PeekStageBuilder.textFact(id: "dh-reason", label: "Reason", value: reasonWords, isWide: true)
        reasonRow.isValueWorded = true
        let sourceLabel = todaysSource
        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(id: "g-order", title: "Order", rows: orderGroupRows),
            PeekDetailGroupViewModel(
                id: "g-ended",
                title: "How it ended",
                trailingNote: "at \(context.clock.formattedTime)",
                rows: [
                    PeekStageBuilder.textFact(id: "dh-when", label: isRejected ? "Rejected" : "Cancelled", value: "\(endWall.calendarDate.label), \(whenText) ET", isWide: true),
                    reasonRow,
                    isOptionOrCombo ? underlyingFact : PeekStageBuilder.textFact(id: "dh-px", label: isRejected ? "Price when rejected" : "Price at the cancel", value: KeelFormat.price(pxAtCancel), note: gapPhrase(pxAtCancel), isWide: true)
                ] + (isRejected || isOptionOrCombo ? [] : [
                    PeekStageBuilder.textFact(
                        id: "dh-before",
                        label: "\(extremeWord) this trade date to \(whenText)",
                        value: KeelFormat.price(beforeVal),
                        note: "\(gapPhrase(beforeVal)), at \(KeelFormat.timeOfDay(minute: beforeMin))",
                        tooltip: "From \(tdStartTimeText) the evening before; the order may have worked on earlier days too",
                        isWide: true
                    ),
                    afterDetailFact
                ])
            ),
            PeekDetailGroupViewModel(
                id: "g-record",
                title: "Record",
                rows: [
                    PeekStageBuilder.chipFact(id: "dr-src", label: "Source", text: sourceLabel, tone: .plain, iconName: "info"),
                    PeekStageBuilder.textFact(id: "dr-td", label: "Trade date", value: cancelTD.label),
                    PeekStageBuilder.sentenceFact(id: "dr-note", text: CompletedOrder.cancelledTodayOnlySentence, tone: .muted)
                ]
            )
        ]

        let tabs: [PeekTabId] = [.overview, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: range))

        let ansPxSuffix = priceText.map { " @ \($0)" } ?? ""
        let shortReason = completed.displayStatusText.isEmpty ? "Cancelled" : completed.displayStatusText
        let tally = OrderTally(ord)
        let part = tally.isInPart ? "\(KeelFormat.quantity(tally.filled)) of \(KeelFormat.quantity(tally.total)) filled \u{00B7} " : ""
        let includeSourceInSay = (shortReason.count + part.count + sourceLabel.count) <= 36
        let sayRest = "\(part)\(whenText)\(includeSourceInSay ? " \u{00B7} \(sourceLabel)" : "")"
        let sayLine = (completed.displayStatusText.isEmpty ? context.phrases.line(shortReason) : context.phrases.reason(shortReason))
            + " \u{00B7} " + context.phrases.line(sayRest)

        let head = context.makeHead(
            eyebrowBold: sym,
            eyebrowMuted: combination?.name ?? (isOptionOrCombo ? context.contractWithoutSymbol(ord.contract) : companyName),
            answerValue: "\(sideWord) \(KeelFormat.quantity(ord.totalQuantity))\(ansPxSuffix)",
            answerTone: .plain,
            answerWord: typeWord,
            pillText: completed.endLabel,
            pillTone: .plain,
            sentence: sayLine,
            rightColumnMode: .quote,
            quotedSymbol: sym,
            isMutedAName: true,
            isSentenceWorded: true
        )

        let placeAgainAction = PeekCommandAction.placeCancelledAgain(orderId: ord.id, symbol: sym)

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-again",
                    title: "Place Again\u{2026}",
                    keyCap: nil,
                    tooltip: ord.isCombo
                        ? "The strategy builder opens with: \(String(sentence.dropLast()))"
                        : "The order window opens with: \(String(sentence.dropLast()))",
                    tooltipAlignment: .leading,
                    action: placeAgainAction,
                    isEnabled: !ord.isUnknownCombination,
                    disabledReason: ord.isUnknownCombination ? context.localizer.string("portfolio.menu.legsUnknown") : nil
                )
            ],
            moreItems: []
        )

        return PeekKindPayload(
            kind: .cancelledOrder,
            accessibilityLabel: "Preview: \(traded), \(isRejected ? "rejected" : "cancelled") order",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "xmark",
                title: traded,
                kindLabel: isRejected ? "Rejected order" : "Cancelled order",
                openTooltip: isRejected ? "Show this order on Orders" : "Show this order on Cancelled"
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
                text: ord.isCombo
                    ? "Place Again\u{2026} opens the strategy builder with these legs; nothing is sent."
                    : "Place Again\u{2026} opens the order window with these values; nothing is sent.",
                iconName: "info"
            ),
            openReturnAction: .showCancelledInPortfolio(orderId: completed.id)
        )
    }

    // MARK: - Kind 9 (`Q-P-Day`): Past / Replayed Trading Day Account P&L Curve (`PANEL.md` §3.1–3.2 row 9 & §W.4)

    internal static func buildTradingDay(
        tradeDate: TradeDate,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let day = context.dayCurve(tradeDate)
        let dayLabel = tradeDate.label
        let isRunning = tradeDate == context.clock.tradeDate
        let plot = PeekPanelMetrics.stageGeometry.plot

        let values = day.points.map(\.dayPnL)
        let lo = min(0.0, values.min() ?? 0.0)
        let hi = max(0.0, values.max() ?? 0.0)
        let ySpan = (hi - lo) > 1e-6 ? (hi - lo) : 1.0

        func x(at moment: Date) -> Double {
            plot.minX + day.fraction(at: moment) * plot.width
        }
        func yForPnL(_ v: Double) -> Double {
            plot.minY + 10.0 + ((hi - v) * (plot.height - 20.0)) / ySpan
        }

        let curveCoords = day.points.map { pt in
            "\(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(x(at: pt.moment)))) \(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(yForPnL(pt.dayPnL))))"
        }
        let curvePath = curveCoords.isEmpty ? "" : ("M" + curveCoords.joined(separator: "L"))

        let sepXs = day.sessions.dropFirst().map { x(at: $0.startTimestamp) }
        let shownClock = context.clock.shownClock
        let xLabels: [PeekStageXAxisLabel] = {
            let shownSessions = Array(day.sessions.dropFirst(2))
            var prevLocalDay = day.sessions.first.map { shownClock.localEpochDay(of: $0.startTimestamp) }
            return shownSessions.map { session in
                let label: String
                if shownClock.isDefault {
                    label = KeelFormat.timeOfDay(minute: session.startMinuteET)
                } else {
                    let localDay = shownClock.localEpochDay(of: session.startTimestamp)
                    let showWeekday = !shownClock.isNewYork && prevLocalDay != nil && localDay != prevLocalDay
                    prevLocalDay = localDay
                    label = shownClock.tick(of: session.startTimestamp, showWeekday: showWeekday)
                }
                return PeekStageXAxisLabel(x: x(at: session.startTimestamp), label: label)
            }
        }()

        let dayFills = context.executions
            .filter { context.clock.schedule.tradeDate(at: $0.timestamp) == tradeDate }
            .sorted { $0.timestamp < $1.timestamp }

        let markers: [PeekStageMarkerSpec] = dayFills.compactMap { f in
            guard let pnl = day.pnl(at: f.timestamp) else { return nil }
            let isSold = (f.side == .sell)
            let signPrefix = isSold ? "\u{2212}" : "+"
            return PeekStageMarkerSpec(
                id: "mk-\(f.id)",
                explicitX: x(at: f.timestamp),
                price: pnl,
                tone: isSold ? .down : .up,
                label: "\(signPrefix)\(KeelFormat.quantity(f.quantity)) \(f.contract.symbol)"
            )
        }

        let closeMinute = context.clock.closeMinuteET(on: tradeDate)
        let isBeforeClose = isRunning && context.clock.timestamp < tradeDate.easternDate(minuteOfDay: closeMinute)
        // The running day has a figure of IB's own, whether or not its fills are known.
        let accountPnL = context.account.missing.contains(.dayPnL) ? nil : context.account.dayPnL
        let closePnL = (isBeforeClose ? accountPnL : day.closePnL) ?? .nan
        let closeLine2 = isBeforeClose
            ? "at \(context.clock.formattedTime)"
            : "at the \(KeelFormat.timeOfDay(minute: closeMinute)) close"
        // `Now` is the account's number, the one the header shows; the curve ends at its last bar.
        let endOfDayPnL = (isRunning ? accountPnL : values.last) ?? .nan

        var levels: [PeekStageLevelSpec] = day.points.isEmpty ? [] : [
            PeekStageLevelSpec(
                id: "zero",
                price: 0.0,
                priceText: "0.00",
                tone: .plain,
                label: "Zero",
                line2: "no gain, no loss"
            ),
            PeekStageLevelSpec(
                id: "close-pnl",
                price: closePnL,
                priceText: KeelFormat.signed(closePnL, decimals: 2),
                tone: abs(closePnL) < 0.005 ? .plain : closePnL > 0 ? .up : .down,
                label: "Day P&L",
                line2: closeLine2
            )
        ]
        if !isRunning, !day.points.isEmpty {
            levels.append(
                PeekStageLevelSpec(
                    id: "end-pnl",
                    price: endOfDayPnL,
                    priceText: KeelFormat.signed(endOfDayPnL, decimals: 2),
                    tone: .plain,
                    label: "At 8:00 PM",
                    line2: "end of the trade date"
                )
            )
        }

        let stage = PeekStageBuilder.buildCustomStage(
            yForValue: yForPnL,
            xLabels: xLabels,
            separatorXs: sepXs,
            levels: levels,
            markers: markers,
            customPaths: day.points.isEmpty ? [] : [PeekStageCustomPath(id: "day-curve", path: curvePath, style: .line1)],
            statusText: day.statusText,
            hasClockFormattedXLabels: !shownClock.isDefault
        )

        let sourceNote = context.localizer.string("portfolio.filledTip")

        let totalRealized = dayFills.compactMap(\.realizedPnL).reduce(0.0, +)
        let hasRealized = dayFills.contains { $0.realizedPnL != nil }
        let totalCommissions = dayFills.compactMap(\.commission).reduce(0.0, +)
        let fillsWord = "\(dayFills.count) \(dayFills.count == 1 ? "fill" : "fills")"

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            PeekStageBuilder.signedFact(
                id: "f-day",
                label: "Day P&L",
                value: closePnL,
                decimals: 2,
                riseAndFall: context.riseAndFall,
                tooltip: "Account day P&L \(closeLine2)"
            ),
            PeekStageBuilder.signedFact(
                id: "f-end",
                label: isRunning ? "Now" : "At 8:00 PM",
                value: endOfDayPnL,
                decimals: 2,
                riseAndFall: context.riseAndFall
            ),
            hasRealized
                ? PeekStageBuilder.signedFact(id: "f-real", label: "Realized", value: totalRealized, decimals: 2, riseAndFall: context.riseAndFall)
                : PeekStageBuilder.textFact(id: "f-real", label: "Realized", value: "None", tone: .muted),
            PeekStageBuilder.textFact(id: "f-comm", label: "Commissions", value: KeelFormat.decimal(totalCommissions, decimals: 2)),
            PeekStageBuilder.textFact(id: "f-cnt", label: "Fills", value: fillsWord),
            PeekStageBuilder.chipFact(id: "f-src", label: "Source", text: todaysSource, tone: .plain, iconName: "info")
        ])

        let fillDetailRows: [PeekFactRowViewModel] = dayFills.isEmpty
            ? [PeekStageBuilder.sentenceFact(id: "df-empty", text: "No fills recorded on this trade date.", tone: .muted)]
            : dayFills.map { f in
                let fw = EasternWallTime(date: f.timestamp)
                let verb = f.side == .sell ? "Sold" : "Bought"
                let timePrefix = (fw.calendarDate != tradeDate) ? "\(fw.calendarDate.weekday.shortName) " : ""
                let noteText = f.realizedPnL.map { "realized \(KeelFormat.signed($0, decimals: 2))" }
                return PeekStageBuilder.textFact(
                    id: "df-\(f.id)",
                    label: "\(timePrefix)\(KeelFormat.timeOfDay(minute: fw.minuteOfDay))",
                    value: "\(verb) \(KeelFormat.quantity(f.quantity)) \(f.contract.displayLabel) @ \(KeelFormat.price(f.price, isOption: f.contract.kind == .option))",
                    tone: f.side == .sell ? .down : .up,
                    riseAndFall: context.riseAndFall,
                    note: noteText,
                    isWide: true
                )
            }

        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(id: "g-fills", title: "Fills on \(dayLabel)", trailingNote: fillsWord, rows: fillDetailRows),
            PeekDetailGroupViewModel(
                id: "g-record",
                title: "Record",
                rows: [
                    PeekStageBuilder.chipFact(id: "dr-src", label: "Source", text: todaysSource, tone: .plain, iconName: "info"),
                    PeekStageBuilder.textFact(id: "dr-td", label: "Trade date", value: dayLabel),
                    PeekStageBuilder.sentenceFact(id: "dr-note", text: sourceNote, tone: .muted)
                ]
            )
        ]

        // Kind 9 has Overview · Details with NO range control (`PANEL.md` §3.2 row 9: "no range control: the picture is one trade date").
        let tabRow = context.makeTabRow(tabs: [.overview, .details], chartTabs: [], rangeMode: .none)

        let replayDayAction = PeekCommandAction.replayMoment(
            tradeDate: tradeDate,
            relativeMinuteET: closeMinute,
            symbol: dayFills.last?.contract.symbol
        )

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-replayday",
                    title: "Replay This Day",
                    keyCap: nil,
                    tooltip: "Replay \(dayLabel) on Trade",
                    tooltipAlignment: .leading,
                    action: replayDayAction
                )
            ],
            moreItems: []
        )

        let head = context.makeHead(
            eyebrowBold: dayLabel,
            eyebrowMuted: isRunning ? context.frozenText ?? todaysSource : todaysSource,
            answerValue: KeelFormat.signed(closePnL, decimals: 2),
            answerTone: PeekSemanticTone.directional(closePnL),
            answerWord: "day P&L",
            pillText: fillsWord,
            pillTone: .plain,
            sentence: "\(dayLabel) \u{00B7} \(todaysSource)",
            rightColumnMode: .none,
            quotedSymbol: nil
        )

        return PeekKindPayload(
            kind: .tradingDay,
            accessibilityLabel: "Preview: \(dayLabel), trading day",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "calendar",
                title: dayLabel,
                kindLabel: "Trading day",
                openTooltip: "Replay \(dayLabel) on Trade"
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
            footer: PeekFooterViewModel(isVisible: true, text: sourceNote, iconName: "info"),
            openReturnAction: replayDayAction
        )
    }
}
