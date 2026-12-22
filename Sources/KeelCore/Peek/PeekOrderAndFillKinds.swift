import Foundation
import KeelDomain
import KeelStorage
import KeelSimulate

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
        let dp = PeekStageBuilder.priceDecimals(for: sym)
        let q = context.quote(forSymbol: sym)
        let lastPx = q.last ?? 100.0
        let inst = CanonicalMarket.instrument(for: sym)
        let companyName = inst?.name ?? order.contract.name ?? sym

        let isOptionOrCombo = (order.contract.kind == .option || order.isCombo)
        let mult = isOptionOrCombo ? order.contract.multiplier : 1
        let isBuy = (order.side == .buy)
        let sideWord = order.side.label
        let orderTone: PeekRailTone = isBuy ? .up : .down
        let remainingQty = order.remainingQuantity
        let typeWord = PeekPositionKinds.orderTypeWord(order.orderType)

        let stockPosition = context.positions.first {
            $0.contract.symbol == sym && $0.contract.kind != .option
        }

        let orderSchedule: SessionSchedule = (order.contract.kind == .option)
            ? BarGenerator.sessionSchedule(for: order.contract)
            : .usEquities
        let desc = OrderDescriber.describe(
            order,
            context: OrderDescriptionContext(
                quote: q,
                now: context.clock.timestamp,
                schedule: orderSchedule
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
        let b5 = context.clock.fiveMinuteBars(for: sym)

        struct ApproachSample {
            let dayOffset: Int
            let minuteET: Int
            let high: Double
            let low: Double
            let isDaily: Bool
        }

        var approachSamples: [ApproachSample] = []
        if let placedDate = knownPlacedAt {
            let pWall = EasternWallTime(date: placedDate)
            let pLinear = pWall.calendarDate.mockDayOffset * 1_440 + pWall.minuteOfDay
            let tdFirstLinear: Int = {
                guard let first = b5.first else { return pLinear }
                let fw = EasternWallTime(date: first.timestamp)
                return fw.calendarDate.mockDayOffset * 1_440 + fw.minuteOfDay
            }()
            if pLinear < tdFirstLinear {
                let lookbackCount = min(252, max(5, 2 - pWall.calendarDate.mockDayOffset))
                let dailyBars = BarGenerator.bars(symbol: sym, interval: .day1, count: lookbackCount)
                for db in dailyBars {
                    let dw = EasternWallTime(date: db.timestamp)
                    let dOff = db.tradeDayOffset ?? dw.calendarDate.mockDayOffset
                    if dOff >= pWall.calendarDate.mockDayOffset && (dOff * 1_440 + dw.minuteOfDay) < tdFirstLinear {
                        approachSamples.append(
                            ApproachSample(dayOffset: dOff, minuteET: dw.minuteOfDay, high: db.high, low: db.low, isDaily: true)
                        )
                    }
                }
            }
            for bar in b5 {
                let bw = EasternWallTime(date: bar.timestamp)
                let bLin = bw.calendarDate.mockDayOffset * 1_440 + bw.minuteOfDay
                if bLin + 5 > pLinear {
                    approachSamples.append(
                        ApproachSample(dayOffset: bw.calendarDate.mockDayOffset, minuteET: bw.minuteOfDay, high: bar.high, low: bar.low, isDaily: false)
                    )
                }
            }
        } else {
            for bar in b5 {
                let bw = EasternWallTime(date: bar.timestamp)
                approachSamples.append(
                    ApproachSample(dayOffset: bw.calendarDate.mockDayOffset, minuteET: bw.minuteOfDay, high: bar.high, low: bar.low, isDaily: false)
                )
            }
        }

        let fallbackSample = ApproachSample(
            dayOffset: context.clock.calendarDayOffset,
            minuteET: context.clock.calendarMinuteET,
            high: lastPx,
            low: lastPx,
            isDaily: false
        )
        let closestSample = approachSamples.reduce(approachSamples.first ?? fallbackSample) { best, candidate in
            if waitsForLower {
                return candidate.low < best.low ? candidate : best
            } else {
                return candidate.high > best.high ? candidate : best
            }
        }
        let closestPx = waitsForLower ? closestSample.low : closestSample.high
        let closestGap = chartLevelPrice.map { abs(closestPx - $0) } ?? 0.0
        let closestAtPhrase: String = closestSample.isDaily
            ? "on \(TradeDate(mockDayOffset: closestSample.dayOffset).shortLabel)"
            : "at \(KeelFormat.timeOfDay(minute: closestSample.minuteET))"

        // Remaining active minutes today (`Can still fill today` meter)
        let tradeDate = TradeDate(mockDayOffset: context.clock.tradeDayOffset)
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
            let nowMin = context.clock.calendarMinuteET
            if lastCoveredEndMinute >= nowMin {
                return lastCoveredEndMinute - nowMin
            }
            return 0
        }()
        let workPercent = totalWorkMinutes > 0
            ? (Double(remainingMinutesToday) / totalWorkMinutes) * 100.0
            : 0.0

        // Position after fill
        let fillRefPx = rawPrimaryPx ?? lastPx
        let sharesAfterFill: Int = {
            guard !isOptionOrCombo else { return 0 }
            let delta = isBuy ? remainingQty : -remainingQty
            return (stockPosition?.quantity ?? 0) + delta
        }()
        let avgAfterFill: Double = {
            guard !isOptionOrCombo else { return fillRefPx }
            guard let pos = stockPosition else { return fillRefPx }
            if isBuy && pos.quantity > 0 && (pos.quantity + remainingQty) > 0 {
                return (pos.averagePrice * Double(pos.quantity) + fillRefPx * Double(remainingQty))
                    / Double(pos.quantity + remainingQty)
            }
            if !isBuy && pos.quantity < 0 && (abs(pos.quantity) + remainingQty) > 0 {
                return (pos.averagePrice * Double(abs(pos.quantity)) + fillRefPx * Double(remainingQty))
                    / Double(abs(pos.quantity) + remainingQty)
            }
            return pos.averagePrice
        }()

        // Stage levels & markers
        var levels: [PeekStageLevelSpec] = [
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.decimal(lastPx, decimals: dp),
                tone: .last,
                label: "Last",
                line2: "\(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
            )
        ]

        let range = context.selectedRange
        let series = context.clock.series(for: sym, range: range)

        if let px = chartLevelPrice {
            let orderSpan: PeekLevelTimeSpan? = knownPlacedAt.map {
                PeekLevelTimeSpan(from: PeekStageMoment(date: $0), to: nil)
            }
            levels.append(
                PeekStageLevelSpec(
                    id: "order",
                    price: px,
                    priceText: KeelFormat.decimal(px, decimals: dp),
                    tone: orderTone,
                    label: "\(sideWord) \(typeWord) \u{00D7} \(KeelFormat.integer(order.totalQuantity))",
                    line2: "\(PeekStageBuilder.awayText(price: px, from: lastPx)) \u{00B7} \(desc.state.lowercased())",
                    line3: "closest \(KeelFormat.decimal(closestGap, decimals: dp)) \(waitsForLower ? "above" : "below")",
                    span: orderSpan
                )
            )
        }
        if let pos = stockPosition {
            levels.append(
                PeekStageLevelSpec(
                    id: "avg",
                    price: pos.averagePrice,
                    priceText: KeelFormat.decimal(pos.averagePrice, decimals: dp),
                    tone: .avg,
                    label: "Average cost",
                    line2: "\(PeekStageBuilder.awayText(price: pos.averagePrice, from: lastPx)) \u{00B7} held \(KeelFormat.integer(pos.quantity))"
                )
            )
        }

        var markers: [PeekStageMarkerSpec] = []
        if let placedDate = knownPlacedAt {
            let pWall = EasternWallTime(date: placedDate)
            let pDay = pWall.calendarDate.mockDayOffset
            let pMin = pWall.minuteOfDay
            let isInSeries: Bool = {
                guard let firstBar = series.bars.first else { return false }
                let fw = EasternWallTime(date: firstBar.timestamp)
                let fDay = range.isDailyBars
                    ? (firstBar.tradeDayOffset ?? fw.calendarDate.mockDayOffset)
                    : fw.calendarDate.mockDayOffset
                let fMin = range.isDailyBars ? 0 : fw.minuteOfDay
                return (pDay * 1_440 + pMin) >= (fDay * 1_440 + fMin)
            }()
            if isInSeries {
                let pxThen = BarGenerator.price(symbol: sym, dayOffset: pDay, minuteET: pMin) ?? lastPx
                let dayTag = (pDay == context.clock.tradeDayOffset) ? "today" : pWall.calendarDate.shortLabel
                markers.append(
                    PeekStageMarkerSpec(
                        id: "mk-placed",
                        moment: PeekStageMoment(dayOffset: pDay, minuteET: pMin),
                        price: pxThen,
                        tone: .plain,
                        label: "Placed \(KeelFormat.timeOfDay(minute: pMin))",
                        dayLabel: "Placed \(dayTag)"
                    )
                )
            }
        }
        if range == .oneDay, chartLevelPrice != nil, !closestSample.isDaily {
            markers.append(
                PeekStageMarkerSpec(
                    id: "mk-closest",
                    moment: PeekStageMoment(dayOffset: closestSample.dayOffset, minuteET: closestSample.minuteET),
                    price: closestPx,
                    tone: .accent,
                    label: "Closest \(KeelFormat.timeOfDay(minute: closestSample.minuteET))"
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
            decimals: dp
        )

        // Overview 6 facts
        let marketSidePx: Double = isStopDriven ? lastPx : (isBuy ? (q.ask ?? lastPx) : (q.bid ?? lastPx))
        let marketSideWord = isStopDriven ? "Last" : (isBuy ? "Ask" : "Bid")
        let notionalCost = fillRefPx * Double(remainingQty * mult)

        let placedDisplayValue: String
        let placedTone: PeekSemanticTone
        let placedTip: String
        if let placedDate = knownPlacedAt {
            let pw = EasternWallTime(date: placedDate)
            let prefix = (pw.calendarDate.mockDayOffset == context.clock.tradeDayOffset) ? "Today" : pw.calendarDate.shortLabel
            placedDisplayValue = "\(prefix) \(KeelFormat.timeOfDay(minute: pw.minuteOfDay))"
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
                value: KeelFormat.decimal(abs(marketSidePx - px), decimals: dp),
                tooltip: "\(marketSideWord) \(KeelFormat.decimal(marketSidePx, decimals: dp)) at \(context.clock.formattedTime); it can \(isStopDriven ? "trigger" : "fill") once the \(marketSideWord.lowercased()) reaches \(KeelFormat.decimal(px, decimals: dp))"
            )
        } else {
            let val = isOptionOrCombo
                ? (rawPrimaryPx.map { KeelFormat.decimal($0, decimals: 2) } ?? "Market")
                : KeelFormat.decimal(marketSidePx, decimals: dp)
            firstFact = PeekStageBuilder.textFact(
                id: "f-pxnow",
                label: isOptionOrCombo ? "Price" : "Price now",
                value: val,
                tooltip: isOptionOrCombo ? "The order\u{2019}s price for the option" : "A market order fills at the price there is"
            )
        }

        let sixthFact: PeekFactRowViewModel
        if isOptionOrCombo {
            sixthFact = PeekStageBuilder.textFact(
                id: "f-filled",
                label: "Filled",
                value: "\(KeelFormat.integer(order.filledQuantity)) of \(KeelFormat.integer(order.totalQuantity))"
            )
        } else {
            sixthFact = PeekStageBuilder.textFact(
                id: "f-after",
                label: "After a fill",
                value: "\(KeelFormat.integer(sharesAfterFill)) @ \(KeelFormat.decimal(avgAfterFill, decimals: dp))",
                tooltip: "The position and its average cost if all \(KeelFormat.integer(remainingQty)) fill at \(KeelFormat.decimal(fillRefPx, decimals: dp))"
            )
        }

        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            firstFact,
            PeekStageBuilder.textFact(id: "f-placed", label: "Placed", value: placedDisplayValue, tone: placedTone, tooltip: placedTip),
            PeekStageBuilder.textFact(
                id: "f-hours",
                label: "Trading hours",
                value: desc.hoursText,
                mark: desc.hoursMark.isEmpty ? nil : desc.hoursMark,
                tooltip: desc.hoursChoice.hint
            ),
            PeekStageBuilder.meterFact(
                id: "f-left",
                label: "Can still fill today",
                valueText: remainingMinutesToday > 0 ? formatRemainingDuration(minutes: remainingMinutesToday) : "Not now",
                percent: workPercent,
                tooltip: remainingMinutesToday > 0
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
        ])

        // Details groups (incl. `QP.coverage` bar for stock/ETF orders and `T23` waiting reason / stop-gap warning)
        let coverageBar: PeekCoverageBarViewModel? = (order.contract.kind == .option)
            ? nil
            : PeekStageBuilder.buildCoverageBar(
                choice: desc.hoursChoice,
                schedule: orderSchedule,
                clock: context.clock
            )
        let statusSentence = orderSchedule.statusSentence(
            choice: desc.hoursChoice,
            tif: order.tif,
            now: context.clock.timestamp
        )

        let waiting = order.waitingReason(now: context.clock.timestamp, schedule: orderSchedule)
        let groups = OrderGroup.group(context.openOrders, now: context.clock.timestamp)
        let stopGap = groups
            .flatMap(\.members)
            .first(where: { $0.order.id == order.id })?
            .stopGapWarning

        var orderDetailRows: [PeekFactRowViewModel] = [
            PeekStageBuilder.sentenceFact(id: "do-sent", text: desc.sentence),
            PeekStageBuilder.textFact(id: "do-id", label: "IB order id", value: order.orderId > 0 ? String(order.orderId) : "Not yet"),
            PeekStageBuilder.textFact(id: "do-placed", label: "Placed", value: placedDisplayValue, tone: placedTone),
            PeekStageBuilder.textFact(id: "do-tif", label: "Time in force", value: order.tif.label, tooltip: order.tif.note),
            PeekStageBuilder.textFact(id: "do-state", label: "State", value: desc.state, tooltip: desc.stateNote)
        ]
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
        if order.clientId != 0 {
            orderDetailRows.append(
                PeekStageBuilder.sentenceFact(
                    id: "do-foreign",
                    text: "Placed in another app. Keel can only cancel it with Cancel all.",
                    tone: .muted
                )
            )
        }

        let bidPx = q.bid ?? lastPx
        let askPx = q.ask ?? lastPx
        var againstRows: [PeekFactRowViewModel] = [
            PeekStageBuilder.textFact(id: "da-last", label: "Last", value: KeelFormat.decimal(lastPx, decimals: dp)),
            PeekStageBuilder.textFact(id: "da-ba", label: "Bid \u{00D7} ask", value: "\(KeelFormat.decimal(bidPx, decimals: dp)) \u{00D7} \(KeelFormat.decimal(askPx, decimals: dp))")
        ]
        if let px = chartLevelPrice {
            againstRows.append(
                PeekStageBuilder.textFact(
                    id: "da-from",
                    label: "From the last price",
                    value: KeelFormat.decimal(abs(px - lastPx), decimals: dp),
                    note: PeekStageBuilder.awayText(price: px, from: lastPx),
                    isWide: true
                )
            )
            let closestLabel = (knownPlacedAt != nil) ? "Closest since placed" : "Closest this trade date"
            againstRows.append(
                PeekStageBuilder.textFact(
                    id: "da-near",
                    label: closestLabel,
                    value: KeelFormat.decimal(closestPx, decimals: dp),
                    note: "\(KeelFormat.decimal(closestGap, decimals: dp)) \(waitsForLower ? "above" : "below") the \(priceKindWord), \(closestAtPhrase)",
                    isWide: true
                )
            )
        }
        againstRows.append(
            PeekStageBuilder.rangeFact(
                id: "da-reg",
                label: "Regular range",
                low: q.low ?? lastPx,
                high: q.high ?? lastPx,
                at: lastPx,
                decimals: dp,
                tooltip: "High and low of the Regular session; the dot is the last price",
                isWide: true
            )
        )

        var ifFillsRows: [PeekFactRowViewModel] = []
        if !isOptionOrCombo {
            ifFillsRows.append(PeekStageBuilder.textFact(id: "dif-pos", label: "Position", value: "\(KeelFormat.integer(sharesAfterFill)) shares"))
            ifFillsRows.append(PeekStageBuilder.textFact(id: "dif-avg", label: "Average cost", value: KeelFormat.decimal(avgAfterFill, decimals: dp)))
        }
        ifFillsRows.append(
            PeekStageBuilder.textFact(
                id: "dif-cost",
                label: isBuy ? "Cost" : "Proceeds",
                value: KeelFormat.decimal(notionalCost, decimals: 2)
            )
        )
        if !isOptionOrCombo {
            let estCommMin = max(1.00, Double(remainingQty) * 0.0035)
            let estCommMax = max(1.00, min(Double(remainingQty) * 0.0085, notionalCost * 0.01))
            ifFillsRows.append(
                PeekStageBuilder.textFact(
                    id: "dif-comm",
                    label: "Commission, IB est.",
                    value: "\(KeelFormat.decimal(estCommMin, decimals: 2)) \u{2013} \(KeelFormat.decimal(max(estCommMin, estCommMax), decimals: 2))",
                    tooltip: "IB\u{2019}s estimate from the order preview (what-if)"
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

        let ansPriceSuffix = rawPrimaryPx.map { " @ \(KeelFormat.decimal($0, decimals: dp))" } ?? ""
        let head = context.makeHead(
            eyebrowBold: sym,
            eyebrowMuted: companyName,
            answerValue: "\(sideWord) \(KeelFormat.integer(order.totalQuantity))\(ansPriceSuffix)",
            answerTone: .plain,
            answerWord: typeWord,
            pillText: desc.state,
            pillTone: .accent,
            sentence: "\(order.tif.label) \u{00B7} \(desc.hoursText) \u{00B7} \(KeelFormat.integer(order.filledQuantity)) of \(KeelFormat.integer(order.totalQuantity)) filled",
            rightColumnMode: .quote,
            quotedSymbol: sym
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
                title: sym,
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
                text: "After Cancel Order\u{2026}, it may still fill until IBKR confirms.",
                iconName: "info"
            ),
            openReturnAction: .showOrderInPortfolio(orderId: order.id, symbol: sym)
        )
    }

    // MARK: - Kind 5 (`QK5`): Execution Fill (`PANEL.md` §3.2 row 5, `fill.js`)

    internal static func buildFill(
        execution: OrderExecution,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let isOption = (execution.contract.kind == .option)
        let sym = execution.contract.symbol
        let fillName = isOption ? execution.contract.displayLabel : sym
        let dp = PeekStageBuilder.priceDecimals(for: sym, samplePrice: execution.price)
        let q = context.quote(forSymbol: sym)
        let lastPx = q.last ?? execution.price
        let inst = CanonicalMarket.instrument(for: sym)
        let companyName = isOption ? fillName : (inst?.name ?? execution.contract.name ?? sym)

        let matchingPos: Position? = isOption
            ? context.positions.first(where: { $0.contract.kind == .option && $0.contract.id == execution.contract.id })
            : context.positions.first(where: { $0.contract.kind != .option && $0.contract.symbol == sym })

        let mult = isOption ? execution.contract.multiplier : 1
        let isSold = (execution.side == .sell)
        let verb = isSold ? "Sold" : "Bought"

        let fillWall = EasternWallTime(date: execution.timestamp)
        let fillCalDay = fillWall.calendarDate.mockDayOffset
        let fillMinute = fillWall.minuteOfDay
        let fillTD = execution.tradeDayOffset ?? BarGenerator.tradeDateOffset(dayOffset: fillCalDay, minuteET: fillMinute)
        let isPastTradeDate = (fillTD != context.clock.tradeDayOffset)
        let whenText = KeelFormat.timeOfDay(minute: fillMinute)

        let sessionKind = execution.sessionKind ?? SessionSchedule.usEquities.session(at: execution.timestamp)
        let sessionLabel = PeekClockSnapshot.displayLabel(for: sessionKind)
        let tradeDateObj = TradeDate(mockDayOffset: fillTD)
        let segForSession = SessionSchedule.usEquities
            .coverage(for: .regular, tradeDate: tradeDateObj, now: execution.timestamp)
            .segments
            .first(where: { $0.kind == sessionKind })
        let sessionTip: String = if let segForSession {
            "\(sessionLabel) session, \(segForSession.startLabel) to \(segForSession.endLabel) ET"
        } else {
            "\(sessionLabel) session"
        }

        let commission = execution.commission ?? 0.0
        let gross = execution.price * Double(execution.quantity * mult)
        let net = isSold ? (gross - commission) : (gross + commission)

        // Position held before & after this fill (`fill.js` lines 22-24)
        let laterSignedDelta: Int = context.executions
            .filter { other in
                other.contract.id == execution.contract.id && other.timestamp > execution.timestamp
            }
            .reduce(0) { acc, other in
                acc + ((other.side == .sell) ? -other.quantity : other.quantity)
            }
        let heldNow = matchingPos?.quantity ?? 0
        let heldAfter = heldNow - laterSignedDelta
        let heldBefore = heldAfter + (isSold ? execution.quantity : -execution.quantity)
        let afterUnit = isOption ? (abs(heldAfter) == 1 ? " contract" : " contracts") : " shares"
        let beforeUnit = isOption ? (abs(heldBefore) == 1 ? " contract" : " contracts") : " shares"

        // 5-minute bars of the fill's own trade date (`past: true` on `1D` when from an earlier trade date)
        let fillDayBars5 = isPastTradeDate
            ? BarGenerator.bars(symbol: sym, interval: .minute5, dayOffset: fillTD)
            : context.clock.fiveMinuteBars(for: sym)
        let fillBar5: Bar? = fillDayBars5.last { bar in
            let bw = EasternWallTime(date: bar.timestamp)
            return bw.calendarDate.mockDayOffset == fillCalDay && bw.minuteOfDay <= fillMinute
        } ?? fillDayBars5.last
        let bar5WallMinute = fillBar5.map { EasternWallTime(date: $0.timestamp).minuteOfDay } ?? fillMinute

        let markerPrice = isOption
            ? (BarGenerator.price(symbol: sym, dayOffset: fillCalDay, minuteET: fillMinute) ?? lastPx)
            : execution.price

        let range = context.selectedRange
        var levels: [PeekStageLevelSpec] = []
        if !isOption {
            levels.append(
                PeekStageLevelSpec(
                    id: "fill",
                    price: execution.price,
                    priceText: KeelFormat.decimal(execution.price, decimals: dp),
                    tone: isSold ? .down : .up,
                    label: "\(verb) \u{00D7} \(KeelFormat.integer(execution.quantity))",
                    line2: "\(PeekStageBuilder.awayText(price: execution.price, from: lastPx)) \u{00B7} \(execution.venue)",
                    span: PeekLevelTimeSpan(from: PeekStageMoment(dayOffset: fillCalDay, minuteET: fillMinute), to: nil)
                )
            )
        }
        let lastLine2Prefix = isOption ? "\(sym) \u{00B7} " : ""
        let lastLine2Time = (isPastTradeDate && range == .oneDay)
            ? "today \(context.clock.formattedTime)"
            : "\(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
        levels.append(
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.decimal(lastPx, decimals: dp),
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
                    priceText: KeelFormat.decimal(pos.averagePrice, decimals: dp),
                    tone: .avg,
                    label: "Average cost",
                    line2: "\(PeekStageBuilder.awayText(price: pos.averagePrice, from: lastPx)) \u{00B7} held \(KeelFormat.integer(heldNow))"
                )
            )
        }

        let dayShortWord = (fillCalDay == 0) ? "today" : fillWall.calendarDate.shortLabel
        let markers: [PeekStageMarkerSpec] = [
            PeekStageMarkerSpec(
                id: "mk-fill",
                moment: PeekStageMoment(dayOffset: fillCalDay, minuteET: fillMinute),
                price: markerPrice,
                tone: isSold ? .down : .up,
                label: "\(verb) \(whenText)",
                dayLabel: "\(verb) \(dayShortWord)"
            )
        ]

        let rawSeries = context.clock.series(for: sym, range: range)
        let stageBars = (range == .oneDay && isPastTradeDate) ? fillDayBars5 : rawSeries.bars
        let stage = PeekStageBuilder.buildPriceStage(
            bars: stageBars,
            range: range,
            mode: rawSeries.mode,
            interval: rawSeries.interval,
            levels: levels,
            markers: markers,
            isPastTradeDate: (range == .oneDay && isPastTradeDate),
            decimals: dp
        )

        // Overview 6 facts
        let realizedFact: PeekFactRowViewModel
        if let realized = execution.realizedPnL {
            let tip = (matchingPos != nil && !isOption)
                ? "Against the average cost \(KeelFormat.decimal(matchingPos?.averagePrice ?? 0.0, decimals: dp)), after commission"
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
                value: KeelFormat.decimal(markerPrice, decimals: dp),
                tooltip: "The underlying\u{2019}s price at \(whenText)"
            )
        } else if !isPastTradeDate {
            sixthFact = PeekStageBuilder.rangeFact(
                id: "f-range",
                label: "Regular range",
                low: q.low ?? lastPx,
                high: q.high ?? lastPx,
                at: execution.price,
                decimals: dp,
                tooltip: "The dot is the fill, \(KeelFormat.decimal(execution.price, decimals: dp)), not the last"
            )
        } else {
            let barLo = fillBar5?.low ?? execution.price
            let barHi = fillBar5?.high ?? execution.price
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
        let barLo = fillBar5?.low ?? markerPrice
        let barHi = fillBar5?.high ?? markerPrice
        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(
                id: "g-fill",
                title: "Fill",
                rows: [
                    PeekStageBuilder.textFact(id: "df-side", label: "Side", value: verb),
                    PeekStageBuilder.textFact(
                        id: "df-qty",
                        label: "Quantity",
                        value: "\(KeelFormat.integer(execution.quantity))\(isOption ? (execution.quantity == 1 ? " contract" : " contracts") : " shares")"
                    ),
                    PeekStageBuilder.textFact(id: "df-px", label: "Price", value: KeelFormat.decimal(execution.price, decimals: 2)),
                    PeekStageBuilder.textFact(id: "df-time", label: "Time", value: "\(fillWall.calendarDate.label), \(whenText) ET"),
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
                    PeekStageBuilder.textFact(id: "dp-before", label: "Held before", value: "\(KeelFormat.integer(heldBefore))\(beforeUnit)"),
                    PeekStageBuilder.textFact(id: "dp-after", label: "Held after", value: "\(KeelFormat.integer(heldAfter))\(afterUnit)"),
                    PeekStageBuilder.textFact(
                        id: "dp-avg",
                        label: "Average cost",
                        value: matchingPos.map { KeelFormat.decimal($0.averagePrice, decimals: 2) } ?? "None held"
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
                    PeekStageBuilder.chipFact(id: "dr-src", label: "Source", text: execution.source.label, tone: .plain, iconName: "info"),
                    PeekStageBuilder.textFact(id: "dr-td", label: "Trade date", value: tradeDateObj.label),
                    PeekStageBuilder.sentenceFact(id: "dr-note", text: execution.source.note, tone: .muted)
                ]
            )
        ]

        let tabs: [PeekTabId] = [.overview, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: range))

        // Relative minute within `fillTD` for Replay jump (handles evening fills before midnight cleanly)
        let replayRelativeMinute = (fillCalDay - fillTD) * 1_440 + fillMinute
        let replayAction = PeekCommandAction.replayMoment(
            dayOffset: fillTD,
            relativeMinuteET: replayRelativeMinute,
            symbol: sym
        )
        let matchedOrderId = context.openOrders.first(where: { $0.orderId == execution.orderId })?.id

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
                        quantity: execution.quantity,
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
            ? ", average cost \(KeelFormat.decimal(matchingPos?.averagePrice ?? 0.0, decimals: 2))."
            : "."
        let footText = "This \(isSold ? "sale" : "buy") left \(KeelFormat.integer(heldAfter)) \(fillName) held\(avgSuffix)"

        let wordTime = (fillCalDay == 0) ? whenText : "\(fillWall.calendarDate.shortLabel) \(whenText)"
        let sayPrefix = execution.realizedPnL.map { "Realized \(KeelFormat.signed($0, decimals: 2)) \u{00B7} " } ?? ""
        // Kind 5 explicitly omits any pill so the answer line stays within the 368 pt width budget (`PANEL.md` §W.5 & §3.2 row 5).
        let head = context.makeHead(
            eyebrowBold: sym,
            eyebrowMuted: companyName,
            answerValue: "\(verb) \(KeelFormat.integer(execution.quantity)) @ \(KeelFormat.decimal(execution.price, decimals: 2))",
            answerTone: .plain,
            answerWord: wordTime,
            pillText: nil,
            sentence: "\(sayPrefix)\(execution.venue) \u{00B7} commission \(KeelFormat.decimal(commission, decimals: 2))",
            rightColumnMode: .quote,
            quotedSymbol: sym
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
        let dp = PeekStageBuilder.priceDecimals(for: sym)
        let q = context.quote(forSymbol: sym)
        let lastPx = q.last ?? 100.0
        let inst = CanonicalMarket.instrument(for: sym)
        let companyName = inst?.name ?? ord.contract.name ?? sym
        let stockPos = context.positions.first { $0.contract.symbol == sym && $0.contract.kind != .option }

        let endTimestamp = completed.completedAt ?? context.clock.timestamp
        let endWall = EasternWallTime(date: endTimestamp)
        let cancelCalDay = endWall.calendarDate.mockDayOffset
        let cancelMinute = endWall.minuteOfDay
        let cancelTD = BarGenerator.tradeDateOffset(dayOffset: cancelCalDay, minuteET: cancelMinute)
        let isPast = (cancelTD != context.clock.tradeDayOffset)
        let whenText = KeelFormat.timeOfDay(minute: cancelMinute)

        let isSell = (ord.side == .sell)
        let sideWord = ord.side.label
        let typeWord = PeekPositionKinds.orderTypeWord(ord.orderType)
        let typeTitle = typeWord.prefix(1).uppercased() + typeWord.dropFirst()
        let isStop = ord.isTriggerHeldOrder && (ord.relevantStopPrice != nil || ord.relevantTriggerPrice != nil)
        let priceKindWord = isStop ? "stop" : "limit"
        let orderPx = PeekPositionKinds.primaryOrderPrice(ord)

        // Waiting direction (`dn` in `cancelled.js`): buy limit or sell stop waited for lower (`Low`), sell limit or buy stop for higher (`High`)
        let waitedForLower = (!isSell != isStop)
        let extremeWord = waitedForLower ? "Low" : "High"
        let extremeSuperlative = waitedForLower ? "Lowest" : "Highest"

        let pxClause = orderPx.map { " \(KeelFormat.decimal($0, decimals: dp))" } ?? ""
        let sentence = "\(sideWord) \(KeelFormat.integer(ord.totalQuantity)) \(sym), \(typeWord)\(pxClause), \(ord.tif.label.lowercased())."

        let dayInfo = CanonicalMarket.dayInfo(tradeDayOffset: cancelTD)
        let tdStartSession = dayInfo.sessions.first
        let tdStartDay = tdStartSession?.startDayOffset ?? (cancelTD - 1)
        let tdStartMin = tdStartSession?.startMinuteET ?? 1_200
        let tdStartTimeText = KeelFormat.timeOfDay(minute: tdStartMin)

        let cancelLinear = cancelCalDay * 1_440 + cancelMinute
        let b5All = (isPast ? BarGenerator.bars(symbol: sym, interval: .minute5, dayOffset: cancelTD) : context.clock.fiveMinuteBars(for: sym))
            .filter { ($0.tradeDayOffset ?? cancelTD) == cancelTD }
        let barsBefore0 = b5All.filter { bar in
            let bw = EasternWallTime(date: bar.timestamp)
            return (bw.calendarDate.mockDayOffset * 1_440 + bw.minuteOfDay) <= cancelLinear
        }
        let barsBefore = barsBefore0.isEmpty ? Array(b5All.prefix(1)) : barsBefore0
        let barsAfter = b5All.filter { bar in
            let bw = EasternWallTime(date: bar.timestamp)
            return (bw.calendarDate.mockDayOffset * 1_440 + bw.minuteOfDay) > cancelLinear
        }

        func pickExtreme(_ slice: [Bar]) -> Bar? {
            guard let first = slice.first else { return nil }
            return slice.reduce(first) { best, candidate in
                waitedForLower ? (candidate.low < best.low ? candidate : best) : (candidate.high > best.high ? candidate : best)
            }
        }
        func extremePrice(_ bar: Bar?) -> Double {
            guard let bar else { return lastPx }
            return waitedForLower ? bar.low : bar.high
        }

        let nearBefore = pickExtreme(barsBefore)
        let nearAfter = pickExtreme(barsAfter)
        let pxAtCancel = BarGenerator.price(symbol: sym, dayOffset: cancelCalDay, minuteET: cancelMinute) ?? lastPx

        func gapPhrase(_ v: Double) -> String {
            if let px = orderPx {
                return "\(KeelFormat.decimal(abs(px - v), decimals: dp)) \(waitedForLower ? "above" : "below") the \(priceKindWord)"
            }
            return "at \(KeelFormat.decimal(v, decimals: dp))"
        }

        let range = context.selectedRange
        let isDaily = range.isDailyBars
        let spanFrom = isDaily
            ? PeekStageMoment(dayOffset: cancelCalDay, minuteET: 0)
            : PeekStageMoment(dayOffset: tdStartDay, minuteET: tdStartMin)

        let lastL2Time = (isPast && range == .oneDay)
            ? "today \(context.clock.formattedTime)"
            : "\(context.clock.sessionLabel) \u{00B7} \(context.clock.formattedTime)"
        var levels: [PeekStageLevelSpec] = [
            PeekStageLevelSpec(
                id: "last",
                price: lastPx,
                priceText: KeelFormat.decimal(lastPx, decimals: dp),
                tone: .last,
                label: "Last",
                line2: lastL2Time
            )
        ]
        if let px = orderPx {
            levels.append(
                PeekStageLevelSpec(
                    id: "cancel-px",
                    price: px,
                    priceText: KeelFormat.decimal(px, decimals: dp),
                    tone: isSell ? .down : .up,
                    label: "\(sideWord) \(typeWord) \u{00D7} \(KeelFormat.integer(ord.totalQuantity))",
                    line2: "\(PeekStageBuilder.awayText(price: px, from: lastPx)) \u{00B7} \(completed.outcome.label.lowercased())",
                    span: PeekLevelTimeSpan(
                        from: spanFrom,
                        to: PeekStageMoment(dayOffset: cancelCalDay, minuteET: cancelMinute)
                    )
                )
            )
        }

        let dayTag = (cancelCalDay == 0) ? "today" : endWall.calendarDate.shortLabel
        let markers: [PeekStageMarkerSpec] = [
            PeekStageMarkerSpec(
                id: "mk-cancel",
                moment: PeekStageMoment(dayOffset: cancelCalDay, minuteET: cancelMinute),
                price: pxAtCancel,
                tone: .plain,
                label: "\(completed.outcome.label) \(whenText)",
                dayLabel: "\(completed.outcome.label) \(dayTag)"
            )
        ]

        let rawSeries = context.clock.series(for: sym, range: range)
        let stageBars = (range == .oneDay && isPast) ? b5All : rawSeries.bars
        let stage = PeekStageBuilder.buildPriceStage(
            bars: stageBars,
            range: range,
            mode: rawSeries.mode,
            interval: rawSeries.interval,
            levels: levels,
            markers: markers,
            isPastTradeDate: (range == .oneDay && isPast),
            cancelledStartNoteTime: orderPx != nil ? tdStartTimeText : nil,
            decimals: dp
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
                value: KeelFormat.decimal(afterVal, decimals: dp),
                tooltip: "\(extremeSuperlative) after the cancel, at \(KeelFormat.timeOfDay(minute: afterMin))"
            )
            afterDetailFact = PeekStageBuilder.textFact(
                id: "dh-after",
                label: "\(extremeWord) since the cancel",
                value: KeelFormat.decimal(afterVal, decimals: dp),
                note: "\(gapPhrase(afterVal)), at \(KeelFormat.timeOfDay(minute: afterMin))",
                isWide: true
            )
        } else {
            afterFact = PeekStageBuilder.textFact(
                id: "f-after",
                label: "\(extremeWord) since \(whenText)",
                value: "None yet",
                tone: .muted
            )
            afterDetailFact = PeekStageBuilder.textFact(
                id: "dh-after",
                label: "\(extremeWord) since the cancel",
                value: "None yet",
                tone: .muted,
                isWide: true
            )
        }

        let notionalBase = orderPx ?? pxAtCancel
        let overviewFacts = PeekStageBuilder.placeFactTooltips([
            PeekStageBuilder.textFact(
                id: "f-pxcancel",
                label: "Price at the cancel",
                value: KeelFormat.decimal(pxAtCancel, decimals: dp),
                tooltip: "At \(whenText): \(gapPhrase(pxAtCancel))"
            ),
            PeekStageBuilder.textFact(id: "f-tif", label: "Time in force", value: ord.tif.label, tooltip: ord.tif.note),
            PeekStageBuilder.textFact(
                id: "f-before",
                label: "\(extremeWord) to \(whenText)",
                value: KeelFormat.decimal(beforeVal, decimals: dp),
                tooltip: "\(extremeSuperlative) price on this trade date, from \(tdStartTimeText) the evening before to the cancel, at \(KeelFormat.timeOfDay(minute: beforeMin)): \(gapPhrase(beforeVal))"
            ),
            afterFact,
            PeekStageBuilder.textFact(
                id: "f-notional",
                label: "\(isSell ? "Proceeds at the " : "Cost at the ")\(orderPx != nil ? priceKindWord : "cancel")",
                value: KeelFormat.decimal(notionalBase * Double(ord.totalQuantity), decimals: 2)
            ),
            PeekStageBuilder.textFact(
                id: "f-held",
                label: "Held now",
                value: stockPos.map { "\(KeelFormat.integer($0.quantity)) shares" } ?? "None",
                tooltip: stockPos != nil ? "The \(sym) position at \(context.clock.formattedTime)" : "No \(sym) position now"
            )
        ])

        var orderGroupRows: [PeekFactRowViewModel] = [
            PeekStageBuilder.sentenceFact(id: "do-sent", text: sentence),
            PeekStageBuilder.textFact(id: "do-type", label: "Type", value: String(typeTitle)),
            PeekStageBuilder.textFact(id: "do-qty", label: "Quantity", value: "\(KeelFormat.integer(ord.totalQuantity)) shares")
        ]
        if let px = orderPx {
            orderGroupRows.append(
                PeekStageBuilder.textFact(id: "do-px", label: isStop ? "Stop" : "Limit", value: KeelFormat.decimal(px, decimals: dp))
            )
        }
        orderGroupRows.append(PeekStageBuilder.textFact(id: "do-tif", label: "Time in force", value: ord.tif.label, tooltip: ord.tif.note))
        orderGroupRows.append(
            PeekStageBuilder.textFact(
                id: "do-placed",
                label: "Placed",
                value: "Not in the record",
                tone: .muted,
                tooltip: "The record holds the cancel, not the time the order was placed",
                isWide: true
            )
        )

        let reasonWords = completed.statusText.isEmpty ? "IBKR gave no reason" : completed.statusText
        let sourceLabel = DataSourceTag.ibGateway.label
        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(id: "g-order", title: "Order", rows: orderGroupRows),
            PeekDetailGroupViewModel(
                id: "g-ended",
                title: "How it ended",
                trailingNote: "at \(context.clock.formattedTime)",
                rows: [
                    PeekStageBuilder.textFact(id: "dh-when", label: "Cancelled", value: "\(endWall.calendarDate.label), \(whenText) ET", isWide: true),
                    PeekStageBuilder.textFact(id: "dh-reason", label: "Reason", value: reasonWords, isWide: true),
                    PeekStageBuilder.textFact(id: "dh-px", label: "Price at the cancel", value: KeelFormat.decimal(pxAtCancel, decimals: dp), note: gapPhrase(pxAtCancel), isWide: true),
                    PeekStageBuilder.textFact(
                        id: "dh-before",
                        label: "\(extremeWord) this trade date to \(whenText)",
                        value: KeelFormat.decimal(beforeVal, decimals: dp),
                        note: "\(gapPhrase(beforeVal)), at \(KeelFormat.timeOfDay(minute: beforeMin))",
                        tooltip: "From \(tdStartTimeText) the evening before; the order may have worked on earlier days too",
                        isWide: true
                    ),
                    afterDetailFact
                ]
            ),
            PeekDetailGroupViewModel(
                id: "g-record",
                title: "Record",
                rows: [
                    PeekStageBuilder.chipFact(id: "dr-src", label: "Source", text: sourceLabel, tone: .plain, iconName: "info"),
                    PeekStageBuilder.textFact(id: "dr-td", label: "Trade date", value: TradeDate(mockDayOffset: cancelTD).label),
                    PeekStageBuilder.sentenceFact(id: "dr-note", text: CompletedOrder.cancelledTodayOnlySentence, tone: .muted)
                ]
            )
        ]

        let tabs: [PeekTabId] = [.overview, .details]
        let tabRow = context.makeTabRow(tabs: tabs, chartTabs: [.overview], rangeMode: .chartRange(selected: range))

        let ansPxSuffix = orderPx.map { " @ \(KeelFormat.decimal($0, decimals: dp))" } ?? ""
        let shortReason = completed.statusText.isEmpty ? "Cancelled" : completed.statusText
        let includeSourceInSay = (shortReason.count + sourceLabel.count) <= 36
        let sayLine = "\(shortReason) \u{00B7} \(whenText)\(includeSourceInSay ? " \u{00B7} \(sourceLabel)" : "")"

        let head = context.makeHead(
            eyebrowBold: sym,
            eyebrowMuted: companyName,
            answerValue: "\(sideWord) \(KeelFormat.integer(ord.totalQuantity))\(ansPxSuffix)",
            answerTone: .plain,
            answerWord: typeWord,
            pillText: completed.outcome.label,
            pillTone: .plain,
            sentence: sayLine,
            rightColumnMode: .quote,
            quotedSymbol: sym
        )

        let placeAgainAction = PeekCommandAction.placeCancelledAgain(
            symbol: sym,
            side: ord.side,
            orderType: ord.orderType,
            quantity: ord.totalQuantity,
            limitPrice: ord.relevantLimitPrice,
            stopPrice: ord.relevantStopPrice ?? ord.relevantTriggerPrice,
            tif: ord.tif
        )

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-again",
                    title: "Place Again\u{2026}",
                    keyCap: nil,
                    tooltip: "The order window opens with: \(String(sentence.dropLast()))",
                    tooltipAlignment: .leading,
                    action: placeAgainAction
                )
            ],
            moreItems: []
        )

        return PeekKindPayload(
            kind: .cancelledOrder,
            accessibilityLabel: "Preview: \(sym), cancelled order",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "xmark",
                title: sym,
                kindLabel: "Cancelled order",
                openTooltip: "Show this order on Cancelled"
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
                text: "Place Again\u{2026} opens the order window with these values; nothing is sent.",
                iconName: "info"
            ),
            openReturnAction: .showCancelledInPortfolio(orderId: completed.id)
        )
    }

    // MARK: - Kind 9 (`Q-P-Day`): Past / Replayed Trading Day Account P&L Curve (`PANEL.md` §3.1–3.2 row 9 & §W.4)

    internal static func buildTradingDay(
        tradeDayOffset: Int,
        context: PeekBuildContext
    ) -> PeekKindPayload {
        let info = CanonicalMarket.dayInfo(tradeDayOffset: tradeDayOffset)
        let plot = PeekPanelMetrics.stageGeometry.plot
        let firstSession = info.sessions.first
        let t0Linear = (firstSession?.startDayOffset ?? (tradeDayOffset - 1)) * 1_440 + (firstSession?.startMinuteET ?? 1_200)
        let sampleSteps = 288
        let totalSpanMinutes = sampleSteps * 5 // 1,440 minutes (8:00 PM to 7:59 PM)

        func dayPnLAtOffsetMinutes(_ elapsed: Int) -> Double {
            let absLinear = t0Linear + elapsed
            let calDay = Int(floor(Double(absLinear) / 1_440.0))
            let calMin = absLinear - calDay * 1_440
            return CanonicalMarket.accountAt(dayOffset: calDay, minuteET: calMin).dayPnL
        }

        let maxElapsed: Int = {
            if tradeDayOffset == 0 && context.clock.isLive {
                let liveElapsed = (context.clock.calendarDayOffset * 1_440 + context.clock.calendarMinuteET) - t0Linear
                return max(5, min(totalSpanMinutes - 1, liveElapsed))
            }
            return totalSpanMinutes - 1
        }()

        var sampledPoints: [(elapsed: Int, pnl: Double)] = []
        var step = 0
        while step <= sampleSteps {
            let elapsed = min(step * 5, maxElapsed)
            sampledPoints.append((elapsed: elapsed, pnl: dayPnLAtOffsetMinutes(elapsed)))
            if elapsed >= maxElapsed {
                break
            }
            step += 1
        }

        let values = sampledPoints.map(\.pnl)
        let lo = min(0.0, values.min() ?? 0.0)
        let hi = max(0.0, values.max() ?? 0.0)
        let ySpan = (hi - lo) > 1e-6 ? (hi - lo) : 1.0

        func xForElapsed(_ elapsed: Int) -> Double {
            plot.minX + (Double(elapsed) / Double(totalSpanMinutes)) * plot.width
        }
        func yForPnL(_ v: Double) -> Double {
            plot.minY + 10.0 + ((hi - v) * (plot.height - 20.0)) / ySpan
        }

        let curveCoords = sampledPoints.map { pt in
            "\(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(xForElapsed(pt.elapsed)))) \(PeekStageBuilder.svgNumber(PeekStageBuilder.round1(yForPnL(pt.pnl))))"
        }
        let curvePath = curveCoords.isEmpty ? "" : ("M" + curveCoords.joined(separator: "L"))

        let sepXs: [Double] = info.sessions.dropFirst().map { sess in
            let elapsed = (sess.startDayOffset * 1_440 + sess.startMinuteET) - t0Linear
            return xForElapsed(elapsed)
        }
        let xLabels: [PeekStageXAxisLabel] = info.sessions.dropFirst(2).map { sess in
            let elapsed = (sess.startDayOffset * 1_440 + sess.startMinuteET) - t0Linear
            return PeekStageXAxisLabel(
                x: xForElapsed(elapsed),
                label: KeelFormat.timeOfDay(minute: sess.startMinuteET)
            )
        }

        let dayFills = context.executions
            .filter { ($0.tradeDayOffset ?? BarGenerator.tradeDateOffset(dayOffset: EasternWallTime(date: $0.timestamp).calendarDate.mockDayOffset, minuteET: EasternWallTime(date: $0.timestamp).minuteOfDay)) == tradeDayOffset }
            .sorted { $0.timestamp < $1.timestamp }

        let markers: [PeekStageMarkerSpec] = dayFills.map { f in
            let fw = EasternWallTime(date: f.timestamp)
            let elapsed = max(0, min(totalSpanMinutes - 1, (fw.calendarDate.mockDayOffset * 1_440 + fw.minuteOfDay) - t0Linear))
            let isSold = (f.side == .sell)
            let signPrefix = isSold ? "\u{2212}" : "+"
            return PeekStageMarkerSpec(
                id: "mk-\(f.id)",
                explicitX: xForElapsed(elapsed),
                price: dayPnLAtOffsetMinutes(elapsed),
                tone: isSold ? .down : .up,
                label: "\(signPrefix)\(KeelFormat.integer(f.quantity)) \(f.contract.symbol)"
            )
        }

        let closeMinute = info.closeMinuteET ?? 960
        let closeElapsed = (tradeDayOffset * 1_440 + closeMinute) - t0Linear
        let closePnL: Double
        let closeLine2: String
        if tradeDayOffset == 0 && context.clock.isLive && closeElapsed > maxElapsed {
            closePnL = context.account.dayPnL
            closeLine2 = "at \(context.clock.formattedTime)"
        } else {
            closePnL = info.dayPnL ?? dayPnLAtOffsetMinutes(max(0, min(totalSpanMinutes - 1, closeElapsed)))
            closeLine2 = "at the \(KeelFormat.timeOfDay(minute: closeMinute)) close"
        }
        let endOfDayPnL = values.last ?? closePnL

        var levels: [PeekStageLevelSpec] = [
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
                tone: closePnL >= 0 ? .up : .down,
                label: "Day P&L",
                line2: closeLine2
            )
        ]
        if tradeDayOffset < 0 || maxElapsed >= totalSpanMinutes - 5 {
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
            customPaths: [PeekStageCustomPath(id: "day-curve", path: curvePath, style: .line1)]
        )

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
                label: tradeDayOffset < 0 ? "At 8:00 PM" : "Now",
                value: endOfDayPnL,
                decimals: 2,
                riseAndFall: context.riseAndFall
            ),
            hasRealized
                ? PeekStageBuilder.signedFact(id: "f-real", label: "Realized", value: totalRealized, decimals: 2, riseAndFall: context.riseAndFall)
                : PeekStageBuilder.textFact(id: "f-real", label: "Realized", value: "None", tone: .muted),
            PeekStageBuilder.textFact(id: "f-comm", label: "Commissions", value: KeelFormat.decimal(totalCommissions, decimals: 2)),
            PeekStageBuilder.textFact(id: "f-cnt", label: "Fills", value: fillsWord),
            PeekStageBuilder.chipFact(id: "f-src", label: "Source", text: info.source.label, tone: .plain, iconName: "info")
        ])

        let fillDetailRows: [PeekFactRowViewModel] = dayFills.isEmpty
            ? [PeekStageBuilder.sentenceFact(id: "df-empty", text: "No fills recorded on this trade date.", tone: .muted)]
            : dayFills.map { f in
                let fw = EasternWallTime(date: f.timestamp)
                let verb = f.side == .sell ? "Sold" : "Bought"
                let timePrefix = (fw.calendarDate.mockDayOffset != tradeDayOffset) ? "\(fw.calendarDate.weekday.shortName) " : ""
                let noteText = f.realizedPnL.map { "realized \(KeelFormat.signed($0, decimals: 2))" }
                return PeekStageBuilder.textFact(
                    id: "df-\(f.id)",
                    label: "\(timePrefix)\(KeelFormat.timeOfDay(minute: fw.minuteOfDay))",
                    value: "\(verb) \(KeelFormat.integer(f.quantity)) \(f.contract.displayLabel) @ \(KeelFormat.decimal(f.price, decimals: 2))",
                    tone: f.side == .sell ? .down : .up,
                    riseAndFall: context.riseAndFall,
                    note: noteText,
                    isWide: true
                )
            }

        let detailGroups: [PeekDetailGroupViewModel] = [
            PeekDetailGroupViewModel(id: "g-fills", title: "Fills on \(info.label)", trailingNote: fillsWord, rows: fillDetailRows),
            PeekDetailGroupViewModel(
                id: "g-record",
                title: "Record",
                rows: [
                    PeekStageBuilder.chipFact(id: "dr-src", label: "Source", text: info.source.label, tone: .plain, iconName: "info"),
                    PeekStageBuilder.textFact(id: "dr-td", label: "Trade date", value: info.label),
                    PeekStageBuilder.sentenceFact(id: "dr-note", text: info.source.note, tone: .muted)
                ]
            )
        ]

        // Kind 9 has Overview · Details with NO range control (`PANEL.md` §3.2 row 9: "no range control: the picture is one trade date").
        let tabRow = context.makeTabRow(tabs: [.overview, .details], chartTabs: [], rangeMode: .none)

        let replayDayAction = PeekCommandAction.replayMoment(
            dayOffset: tradeDayOffset,
            relativeMinuteET: closeMinute,
            symbol: dayFills.last?.contract.symbol
        )

        let cmdBar = context.makeCommandBar(
            buttons: [
                PeekCommandButtonViewModel(
                    id: "cmd-replayday",
                    title: "Replay This Day",
                    keyCap: nil,
                    tooltip: "Replay \(info.label) on Trade",
                    tooltipAlignment: .leading,
                    action: replayDayAction
                )
            ],
            moreItems: []
        )

        let head = context.makeHead(
            eyebrowBold: info.label,
            eyebrowMuted: info.source.label,
            answerValue: KeelFormat.signed(closePnL, decimals: 2),
            answerTone: PeekSemanticTone.directional(closePnL),
            answerWord: "day P&L",
            pillText: fillsWord,
            pillTone: .plain,
            sentence: "\(info.label) \u{00B7} \(info.source.label)",
            rightColumnMode: .none,
            quotedSymbol: nil
        )

        return PeekKindPayload(
            kind: .tradingDay,
            accessibilityLabel: "Preview: \(info.label), trading day",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(
                glyphName: "calendar",
                title: info.label,
                kindLabel: "Trading day",
                openTooltip: "Replay \(info.label) on Trade"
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
            footer: PeekFooterViewModel(isVisible: true, text: info.source.note, iconName: "info"),
            openReturnAction: replayDayAction
        )
    }
}
