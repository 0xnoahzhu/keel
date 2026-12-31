import Foundation
import KeelDomain

// MARK: - Kind 5 of the History: a Trade of an Imported Statement (`PLAN.md` A42, `fill.js` `rec`)

/// A statement names no venue and no order, and the days since it can be missing: nothing is worked out from today's position.
extension PeekOrderAndFillKinds {
    static func buildRecordedTrade(_ trade: RecordedTrade, isKeptFill: Bool = false, context: PeekBuildContext) -> PeekKindPayload {
        let words = HistoryWords(localizer: context.localizer), localizer = context.localizer
        let symbol = trade.contract.symbol, option = trade.contract.option
        let name = words.instrument(trade)
        let last = context.quote(forSymbol: symbol).last ?? .nan
        let price = NSDecimalNumber(decimal: trade.price).doubleValue
        let decimals = PeekStageBuilder.priceDecimals(forPrice: last.isFinite ? last : price)
        let isSold = trade.side == .sell, isEnd = trade.optionEnd != nil
        // English here: the panel writes its texts anew in the language on show.
        let verb = HistoryWords(localizer: .english).side(trade)
        let quantity = words.quantity(trade)
        let wall = EasternWallTime(date: trade.time), time = KeelFormat.timeOfDay(minute: wall.minuteOfDay)
        let isPast = trade.tradeDate != context.clock.tradeDate
        let range = context.selectedRange

        let session = SessionSchedule.usEquities.session(at: trade.time)
        let sessionLabel = PeekClockSnapshot.displayLabel(for: session)
        let amount = abs(trade.amount)
        let net = abs(trade.amount + trade.commission)
        let commission = KeelFormat.money(-trade.commission)

        // The chart is that of the share. An option's own price is no level on it.
        let bar = context.intradayBars(symbol, on: trade.tradeDate).last { $0.timestamp <= trade.time }
        let markerPrice = option == nil ? price : bar?.close ?? .nan
        var levels: [PeekStageLevelSpec] = []
        if option == nil {
            levels.append(PeekStageLevelSpec(
                id: "fill",
                price: price,
                priceText: words.price(trade),
                tone: isSold ? .down : .up,
                label: "\(verb) \u{00D7} \(quantity)",
                line2: PeekStageBuilder.awayText(price: price, from: last),
                span: PeekLevelTimeSpan(from: PeekStageMoment(timestamp: trade.time), to: nil)
            ))
        }
        levels.append(PeekStageLevelSpec(
            id: "last",
            price: last,
            priceText: KeelFormat.price(last),
            tone: .last,
            label: "Last",
            line2: (option == nil ? "" : "\(symbol) \u{00B7} ")
                + (isPast && range == .oneDay ? "today \(context.clock.formattedTime)" : context.timeOfLast(context.quote(forSymbol: symbol)))
        ))
        let shownDay = wall.calendarDate == context.clock.calendarDate ? "today" : wall.calendarDate.shortLabel
        let markerTimeLabel = localizer.clock.isDefault
            ? time
            : localizer.formattedTime(of: trade.time, relativeTo: trade.tradeDate)
        let marker = PeekStageMarkerSpec(
            id: "mk-fill",
            moment: PeekStageMoment(timestamp: trade.time),
            price: markerPrice,
            tone: isEnd ? .plain : isSold ? .down : .up,
            label: "\(verb) \(markerTimeLabel)",
            dayLabel: "\(verb) \(shownDay)"
        )
        let noPrices = words.noReplayReason(trade)
        let series = range == .oneDay && isPast
            ? context.pastDaySeries(for: symbol, on: trade.tradeDate)
            : context.series(for: symbol, range: range)
        let stage = PeekStageBuilder.buildPriceStage(
            bars: noPrices == nil ? series.bars : [],
            range: range,
            mode: series.mode,
            interval: series.interval,
            levels: noPrices == nil && !series.bars.isEmpty ? levels : [],
            markers: noPrices == nil && !series.bars.isEmpty ? [marker] : [],
            isPastTradeDate: range == .oneDay && isPast,
            statusText: noPrices ?? series.statusText,
            currentTradeDate: context.clock.tradeDate,
            decimals: decimals,
            clock: context.clock.shownClock
        )

        func realized(_ id: String) -> PeekFactRowViewModel {
            trade.realizedProfit.map {
                PeekStageBuilder.signedFact(
                    id: id, label: "Realized", value: NSDecimalNumber(decimal: $0).doubleValue, decimals: 2,
                    riseAndFall: context.riseAndFall, tooltip: localizer.string("history.realizedTip")
                )
            } ?? PeekStageBuilder.textFact(id: id, label: "Realized", value: "None: it opened", tone: .muted)
        }
        func barFact(_ id: String, isWide: Bool) -> PeekFactRowViewModel {
            let from = KeelFormat.timeOfDay(minute: bar.map { EasternWallTime(date: $0.timestamp).minuteOfDay } ?? wall.minuteOfDay)
            return PeekStageBuilder.rangeFact(
                id: id,
                label: "Its 5-minute bar" + (isWide ? (option == nil ? "" : " of \(symbol)") + ", from \(from)" : ""),
                low: bar?.low ?? .nan,
                high: bar?.high ?? .nan,
                at: markerPrice,
                decimals: decimals,
                tooltip: isWide
                    ? "Low and high of that bar; the dot is the \(option == nil ? "fill" : "underlying at the fill")"
                    : "Low and high of the bar from \(from); the dot is the fill",
                isWide: isWide
            )
        }
        let facts = PeekStageBuilder.placeFactTooltips([
            realized("f-real"),
            PeekStageBuilder.textFact(
                id: "f-net",
                label: isSold ? "Net proceeds" : "Net cost",
                value: isEnd ? HistoryWords.nothing : KeelFormat.money(net),
                tooltip: isEnd ? nil : "\(KeelFormat.money(amount))\(isSold ? " less " : " plus ")commission \(commission)"
            ),
            PeekStageBuilder.textFact(id: "f-amount", label: localizer.string("history.col.amount"), value: isEnd ? HistoryWords.nothing : KeelFormat.money(amount)),
            PeekStageBuilder.textFact(id: "f-comm", label: "Commission", value: commission),
            PeekStageBuilder.textFact(id: "f-sess", label: "Session", value: sessionLabel),
            option == nil ? barFact("f-bar5", isWide: false) : PeekStageBuilder.textFact(
                id: "f-undthen",
                label: "\(symbol) then",
                value: KeelFormat.price(markerPrice),
                tooltip: "The underlying\u{2019}s price at \(time)"
            )
        ])

        let unit = option == nil ? (trade.quantity == 1 ? " share" : " shares") : (trade.quantity == 1 ? " contract" : " contracts")
        let source = localizer.string(isKeptFill ? "history.source.keptFill" : "history.source")
        let details = [
            PeekDetailGroupViewModel(id: "g-fill", title: localizer.string("history.trade"), rows: [
                PeekStageBuilder.textFact(id: "df-side", label: "Side", value: verb),
                PeekStageBuilder.textFact(id: "df-qty", label: "Quantity", value: "\(quantity)\(unit)"),
                PeekStageBuilder.textFact(id: "df-px", label: "Price", value: isEnd ? HistoryWords.nothing : words.price(trade)),
                PeekStageBuilder.textFact(id: "df-time", label: "Time", value: "\(wall.calendarDate.label), \(time) ET"),
                PeekStageBuilder.textFact(id: "df-gross", label: isSold ? "Proceeds" : "Cost", value: isEnd ? HistoryWords.nothing : KeelFormat.money(amount)),
                PeekStageBuilder.textFact(
                    id: "df-net", label: isSold ? "Net of commission" : "With commission",
                    value: isEnd ? HistoryWords.nothing : KeelFormat.money(net)
                ),
                PeekStageBuilder.textFact(id: "df-sess", label: "Session", value: sessionLabel),
                barFact("df-bar5", isWide: true)
            ]),
            PeekDetailGroupViewModel(id: "g-record", title: "Record", rows: [
                PeekStageBuilder.textFact(id: "dr-td", label: "Trade date", value: trade.tradeDate.label),
                PeekStageBuilder.sentenceFact(id: "dr-note", text: source, tone: .muted)
            ])
        ]

        let tabRow = context.makeTabRow(tabs: [.overview, .details], chartTabs: [.overview], rangeMode: .chartRange(selected: range))
        let replay = PeekCommandAction.replayMoment(
            tradeDate: trade.tradeDate,
            relativeMinuteET: wall.calendarDate.calendarDays(from: trade.tradeDate) * 1_440 + wall.minuteOfDay,
            symbol: symbol
        )
        // The market has answered that it does not know the symbol, or has nothing of that day.
        var isUnknown = isPast && context.market.bars(.day(trade.tradeDate), symbol).value != nil
            && context.dayBars(symbol, on: trade.tradeDate).isEmpty
        if case .unknownSymbol? = context.market.refusal(symbol) { isUnknown = true }
        let refusal = noPrices ?? (isUnknown ? localizer.format("history.noPrices", name) : nil)
        var buttons = [PeekCommandButtonViewModel(
            id: "cmd-replay",
            title: "Replay This Moment",
            tooltip: "Replay \(symbol) on Trade from \(time)",
            tooltipAlignment: .leading,
            action: replay,
            isEnabled: refusal == nil,
            disabledReason: refusal
        )]
        let isOver = option.map { $0.expiry < context.clock.tradeDate } ?? false
        if refusal == nil, !isOver, let contract = trade.contract.contract {
            buttons.append(PeekCommandButtonViewModel(
                id: "cmd-again",
                title: isSold ? "Sell Again\u{2026}" : "Buy Again\u{2026}",
                keyCap: isSold ? "S" : "B",
                tooltip: option != nil
                    ? "Open the \(symbol) option chain to \(isSold ? "sell" : "buy") it again"
                    : "\(isSold ? "Sell " : "Buy ")\(name) in the order window",
                action: .buyOrSellFillAgain(
                    symbol: symbol,
                    side: trade.side,
                    // An order is for whole shares.
                    quantity: max(1, NSDecimalNumber(decimal: trade.quantity).intValue),
                    optionContract: option == nil ? nil : contract
                )
            ))
        }

        let localTrade = localizer.clock.wallTime(of: trade.time)
        let localNow = localizer.clock.wallTime(of: context.clock.timestamp)
        let answerWordText: String
        if localizer.clock.isDefault {
            answerWordText = shownDay == "today" ? time : localizer.language == .english ? "\(shownDay) \(time)" : words.dayAndTime(trade.time)
        } else if localTrade.date == localNow.date {
            answerWordText = localizer.clock.time(minute: localTrade.minuteOfDay)
        } else {
            answerWordText = words.dayAndTime(trade.time)
        }
        let profit = trade.realizedProfit.map { "Realized \(KeelFormat.money($0, signed: true)) \u{00B7} " } ?? ""
        return PeekKindPayload(
            kind: .fill,
            accessibilityLabel: "Preview: \(name), fill",
            bodyHeight: PeekPanelMetrics.bodyHeight,
            usesScrollShadowOnActiveTab: tabRow.activeTab == .details,
            titleBar: context.makeTitleBar(glyphName: "check", title: name, kindLabel: "Fill", hasOpenButton: refusal == nil, openTooltip: "Replay this moment on Trade"),
            head: context.makeHead(
                eyebrowBold: symbol,
                eyebrowMuted: option == nil ? context.instrument(symbol)?.name ?? "" : name,
                answerValue: isEnd ? "\(verb) \(quantity)" : "\(verb) \(quantity) @ \(words.price(trade))",
                answerTone: .plain,
                answerWord: answerWordText,
                pillText: nil,
                sentence: "\(profit)commission \(commission)",
                rightColumnMode: .quote,
                quotedSymbol: refusal == nil ? symbol : nil,
                isMutedAName: option == nil
            ),
            tabRow: tabRow,
            stage: stage,
            optionTimeLeftStrip: nil,
            overviewFacts: facts,
            severalTable: nil,
            bookTab: nil,
            newsItems: [],
            newsSourceCaption: nil,
            detailGroups: details,
            commandBar: context.makeCommandBar(buttons: buttons, moreItems: []),
            footer: PeekFooterViewModel(isVisible: true, text: source, iconName: "info"),
            openReturnAction: replay
        )
    }
}
