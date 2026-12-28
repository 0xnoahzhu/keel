import Foundation
import KeelDomain
import KeelStorage

// What the order window shows, worked out from the draft (`ticket.js`, `hours.js`, `chart.js`).

extension OrderTicketViewModel {
    private var localizer: Localizer { environment.localizer }
    private var phrases: TradingPhrases { environment.phrases }

    private func t(_ key: String, _ arguments: String...) -> String {
        localizer.format(key, arguments: arguments)
    }

    private var isBuying: Bool { draft.side == .buy }

    /// `NVDA`, or the option contract by its full name.
    private var instrument: String { phrases.contractName(draft.contract) }

    // MARK: - Header

    public var header: TicketHeaderSection {
        let quote = environment.quote
        let change = quote?.change
        // An option without a trade has its bid and ask; the close of a stock stands with its name (`A116`).
        var changeText = isOption ? "" : environment.localizer.closeInPlaceOfChange(quote) ?? ""
        if let change {
            changeText = KeelFormat.priceChange(change, of: quote?.last, isOption: isOption)
            if let percent = quote?.changePercent {
                changeText += " (\(KeelFormat.percent(percent)))"
            }
        }
        return TicketHeaderSection(
            title: headerTitle,
            companyName: draft.contract.name ?? "",
            lastText: (isOption ? quote?.last : quote?.shownPrice).map(phrases.price) ?? KeelFormat.emDash,
            changeText: changeText,
            changeTone: (change ?? 0) > 0 ? .up : (change ?? 0) < 0 ? .down : .neutral,
            bidAskText: "\(quote?.bid.map(phrases.price) ?? KeelFormat.emDash) \u{00D7} \(quote?.ask.map(phrases.price) ?? KeelFormat.emDash)",
            sizesText: "\(KeelFormat.integer(quote?.bidSize)) \u{00D7} \(KeelFormat.integer(quote?.askSize))",
            modeTag: environment.modeTag,
            isLive: environment.isLive,
            accountText: environment.accountText,
            marks: headerMarks,
            optionFigures: optionFigures,
            notice: headerNotice
        )
    }

    private var headerTitle: String {
        if let modifiedOrder {
            return t("ticket.title.modify", phrases.title(of: Self.draft(for: modifiedOrder), quote: environment.quote))
        }
        return t(isBuying ? "ticket.title.buy" : "ticket.title.sell", instrument)
    }

    private var headerMarks: [TicketMark] {
        var marks: [TicketMark] = []
        if environment.isReplaying {
            marks.append(TicketMark(title: t("ticket.mark.replay"), help: t("ticket.mark.replayHelp")))
        }
        if let since = environment.frozenSince {
            marks.append(TicketMark(title: t("phrase.frozen"), help: t(environment.areServersAway ? "ticket.mark.serversAwayHelp" : "ticket.mark.frozenHelp", since)))
        } else if environment.quote?.feedKind.isFrozen == true {
            let help = environment.quote?.standstill.map { environment.localizer.standingHelp($0, now: environment.now) }
            marks.append(TicketMark(title: t("phrase.frozen"), help: help ?? t("common.frozenHelp")))
        }
        if environment.areOptionsClosed { marks.append(environment.localizer.closedOptionMark) }
        if environment.isHalted { marks.append(environment.localizer.haltedMark(environment.contract.symbol)) }
        if environment.quote?.feedKind.isDelayed == true {
            marks.append(TicketMark(title: t("phrase.delayed"), help: t("ticket.mark.delayedHelp")))
        }
        return marks
    }

    private var optionFigures: String? {
        guard let option = draft.contract.option else { return nil }
        var parts: [String] = []
        if let volatility = environment.quote?.greeks?.impliedVolatility ?? environment.quote?.optionImpliedVolatility {
            parts.append("IV \(KeelFormat.percent(volatility * 100, decimals: 1, signed: false))")
        }
        if let delta = environment.quote?.greeks?.delta {
            parts.append("Delta \(KeelFormat.decimal(delta))")
        }
        if let expiry = TradeDate(yyyymmdd: option.expiry) {
            parts.append(phrases.daysLeft(OptionExpiryTime.daysLeft(until: expiry, at: environment.now)))
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    private var headerNotice: TicketNotice? {
        if let reason = environment.ineligibilityReason {
            return TicketNotice(t("ticket.fact.ineligible", reason), isRefusal: true)
        }
        return isModifying ? TicketNotice(t("ticket.modify.keeps")) : nil
    }

    // MARK: - Side and Size

    public var side: TicketSideSection {
        let locked = isModifying ? t("ticket.side.locked") : nil
        return TicketSideSection(
            options: [OrderSide.buy, .sell].map { side in
                TicketOption(
                    id: side.rawValue,
                    title: t(side == .buy ? "ticket.side.buy" : "ticket.side.sell"),
                    isSelected: side == draft.side,
                    disabledReason: side == draft.side ? nil : locked
                )
            },
            positionLine: positionLine
        )
    }

    private var positionLine: String {
        let held = environment.heldQuantity
        let amount = KeelFormat.quantity(abs(held))
        let sign = held > 0 ? 1 : held < 0 ? -1 : 0
        guard sign != 0 || environment.arePositionsKnown else { return t("portfolio.positionsAwaited") }
        if isOption {
            let units = t(abs(held) == 1 ? "ticket.word.contract" : "ticket.word.contracts")
            switch (isBuying, sign) {
            case (true, 1): return t("ticket.side.buyAdds", amount, units)
            case (true, -1): return t("ticket.side.buyCovers", amount)
            case (true, _): return t("ticket.side.buyOpens", instrument)
            case (false, 1): return t("ticket.side.sellReduces", amount, units)
            case (false, -1): return t("ticket.side.sellAddsShort", amount)
            case (false, _): return t("ticket.side.sellWrites")
            }
        }
        let symbol = draft.contract.symbol
        switch (isBuying, sign) {
        case (true, 1): return t("ticket.side.buyAdds", amount, symbol)
        case (true, -1): return t("ticket.side.buyCovers", amount)
        case (true, _): return t("ticket.side.buyOpens", symbol)
        case (false, 1): return t("ticket.side.sellReduces", amount, symbol)
        case (false, -1): return t("ticket.side.sellAddsShort", amount)
        case (false, _): return t("ticket.side.sellShort", symbol)
        }
    }

    public var size: TicketSizeSection {
        let modes: [OrderSizeMode] = isOption ? [] : OrderSizeMode.allCases
        // A part of a share that fell away begins the line below, so that no row moves when it is said: `Whole shares only: 10 = $1,843.00 at 184.30`.
        let note = fieldNotes[.size] ?? "", line = sizeLine
        let isJoined = line?.isRefusal == false && note == t("ticket.size.roundedDown", KeelFormat.integer(draft.quantity))
        return TicketSizeSection(
            modes: modes.map {
                TicketOption(id: $0.rawValue, title: t("ticket.size.mode.\($0.rawValue)"), isSelected: $0 == draft.sizeMode)
            },
            field: TicketFieldState(
                id: .size,
                label: sizeLabel,
                text: typedText[.size] ?? sizeText,
                help: isJoined ? "" : note,
                // The line below says what is missing, with the button that adds it.
                error: isRiskWithoutStop ? fieldErrors[.size] : error(for: .size),
                quickPicks: sizePicks
            ),
            line: isJoined ? line.map { TicketNotice("\(note) \($0.text)") } : line,
            addStopTitle: needsStopForRisk ? t("ticket.size.addStop") : nil
        )
    }

    private var sizeLabel: String {
        if isOption { return t("ticket.size.contracts") }
        switch draft.sizeMode {
        case .shares: return t("ticket.size.quantity")
        case .dollars: return t("ticket.size.amount")
        case .riskDollars: return t("ticket.size.risk")
        }
    }

    private var sizeText: String {
        guard draft.sizeMode != .shares else { return KeelFormat.integer(draft.quantity) }
        return currentSize.map { KeelFormat.decimal($0) } ?? ""
    }

    /// Parts of the position to sell: a quarter, a half, all of it.
    private var sizePicks: [TicketOption] {
        guard !isBuying, environment.heldQuantity >= 1 else { return [] }
        return [("25", "25%"), ("50", "50%"), ("100", t("ticket.size.all"))].map { TicketOption(id: $0.0, title: $0.1) }
    }

    private var isRiskWithoutStop: Bool {
        draft.sizeMode == .riskDollars && (!draft.hasBracket || draft.bracketStopPrice == nil)
    }

    private var needsStopForRisk: Bool { isRiskWithoutStop && bracketReason == nil }

    private var sizeLine: TicketNotice? {
        if isRiskWithoutStop {
            return TicketNotice(bracketReason ?? t("ticket.size.riskNeedsStop"), isRefusal: true)
        }
        guard !hasPriceProblem, error(for: .size) == nil else { return nil }
        let price = metrics.price
        if isOption {
            let units = Double(draft.quantity * draft.contract.multiplier)
            return TicketNotice(
                "= \(KeelFormat.usd(price * units)) (\(phrases.price(price)) \u{00D7} \(draft.contract.multiplier) \u{00D7} \(KeelFormat.integer(draft.quantity)))"
            )
        }
        switch draft.sizeMode {
        case .shares:
            return TicketNotice(t("ticket.size.amountAt", KeelFormat.usd(metrics.notional), phrases.price(price)))
        case .dollars:
            let key = metrics.shares == 1 ? "ticket.size.wholeShareOne" : "ticket.size.wholeShares"
            return TicketNotice(metrics.shares > 0
                ? t(key, KeelFormat.integer(metrics.shares))
                : t("ticket.size.belowOne"), isRefusal: metrics.shares == 0)
        case .riskDollars:
            guard let stop = draft.bracketStopPrice, metrics.shares > 0 else {
                return TicketNotice(phrases.text(TicketCalculator.riskSizingNeedsStopMessage), isRefusal: true)
            }
            return TicketNotice(t(
                metrics.shares == 1 ? "ticket.size.riskSumOne" : "ticket.size.riskSum",
                KeelFormat.usd(draft.riskDollars ?? 0),
                KeelFormat.priceDistance(abs(price - stop), near: price),
                KeelFormat.integer(metrics.shares)
            ))
        }
    }

    // MARK: - Order Type

    public var type: TicketTypeSection {
        let entryId = draft.menuEntryId
        var notes: [String] = []
        if let entryId {
            notes.append(phrases.typeNote(entryId, side: draft.side))
            if isOption, entryId.entry.optionTriggerNote != nil {
                notes.append(phrases.text(OrderMenu.optionDefaultTriggerNote))
            }
            if entryId.entry.paperNote != nil {
                notes.append(phrases.text(OrderMenu.paperAcceptedNote))
            }
        }
        return TicketTypeSection(
            title: entryId.map(phrases.typeLabel) ?? draft.orderType,
            groups: OrderMenu.groups.map { group in
                TicketTypeGroup(
                    id: group,
                    title: t("ticket.typeGroup.\(group.rawValue)"),
                    entries: OrderMenu.entries(in: group).map { entry in
                        TicketTypeEntry(
                            id: entry.id,
                            title: phrases.typeLabel(entry.id),
                            isSelected: entry.id == entryId,
                            disabledReason: typeReason(entry.id)
                        )
                    }
                )
            },
            notes: notes,
            message: message
        )
    }

    // MARK: - Prices

    /// The fields of the chosen type, in the order they stand in the window.
    var priceFields: [OrderTicketField] {
        guard let entry = draft.menuEntryId?.entry else { return draft.limitPrice == nil ? [] : [.limitPrice] }
        return entry.fields.map { kind in
            switch kind {
            case .limitPrice: return .limitPrice
            case .stopPrice: return .stopPrice
            case .triggerPrice: return .triggerPrice
            case .trailing: return .trailing
            case .initialStart: return .initialStop
            case .limitOffset: return .limitOffset
            case .pegOffset: return .offset
            case .priceCap: return .priceCap
            }
        }
    }

    public var prices: TicketPriceSection {
        let step = priceIncrement()
        let stepText = KeelFormat.decimal(step, decimals: step < 0.01 ? 4 : 2)
        return TicketPriceSection(
            fields: priceFields.map(priceField),
            summary: hasPriceProblem ? "" : phrases.text(metrics.fieldSummaryLine),
            priceStepText: t([nil, Self.provenRuleId].contains(environment.priceIncrementRule?.ruleId) ? "ticket.price.step" : "ticket.price.stepFromIB", stepText)
        )
    }

    private func priceField(_ field: OrderTicketField) -> TicketFieldState {
        TicketFieldState(
            id: field,
            label: label(for: field),
            text: typedText[field] ?? shownText(for: field),
            help: fieldErrors[field] == nil ? fieldNotes[field] ?? help(for: field) : "",
            error: error(for: field),
            units: units(for: field),
            quickPicks: field == .limitPrice && !isModifying ? limitPicks : [],
            lockedReason: lockedReason(for: field)
        )
    }

    private func shownText(for field: OrderTicketField) -> String {
        if field == .initialStop, field == focusedField, draft.initialStop == nil, let textAtFocus { return textAtFocus }
        return storedText(for: field)
    }

    func label(for field: OrderTicketField) -> String {
        switch field {
        case .size: return sizeLabel
        case .trailing: return t(draft.trailing?.mode == .percent ? "ticket.field.trailingPercent" : "ticket.field.trailing")
        case .offset: return t(draft.offsetMode == .percent ? "ticket.field.offsetPercent" : "ticket.field.offset")
        case .initialStop where isModifying:
            return t(draft.menuEntryId == .trailingMarketIfTouched ? "ticket.field.triggerNow" : "ticket.field.stopNow")
        default: return t("ticket.field.\(field.rawValue)")
        }
    }

    func storedText(for field: OrderTicketField) -> String {
        switch field {
        case .size: return sizeText
        case .trailing: return draft.trailing.map { KeelFormat.typedDistance($0.value) } ?? ""
        case .limitOffset: return KeelFormat.typedDistance(draft.limitOffset ?? 0)
        case .offset: return KeelFormat.typedDistance(draft.offsetValue ?? 0)
        case .goodAfterTime:
            guard let raw = draft.goodAfterTime, !raw.isEmpty else { return "" }
            let shownClock = environment.localizer.clock
            if shownClock.isDefault {
                return phrases.timeWithDay(raw)
            }
            guard let resolved = TypedTime.resolved(easternText: raw, in: shownClock, now: environment.now) else {
                return phrases.timeWithDay(raw)
            }
            let timeText = shownClock.time(minute: resolved.minuteOfDay)
            if TypedTime.namesDay(raw) {
                let dayLabel = WorkspaceDayNames(language: environment.localizer.language).date(resolved.date)
                return "\(dayLabel), \(timeText)"
            }
            return timeText
        case .displaySize: return draft.displaySize.map { KeelFormat.integer($0) } ?? ""
        default: return price(in: field).map(phrases.price) ?? ""
        }
    }

    private func units(for field: OrderTicketField) -> [TicketOption] {
        let mode: OrderOffsetMode
        switch field {
        case .trailing: mode = draft.trailing?.mode ?? .amount
        case .offset where draft.menuEntryId == .relative: mode = draft.offsetMode
        default: return []
        }
        return OrderOffsetMode.allCases.map { TicketOption(id: $0.rawValue, title: $0.symbol, isSelected: $0 == mode) }
    }

    private var limitPicks: [TicketOption] {
        let quote = environment.quote
        return [("bid", quote?.bid), ("mid", quote?.midpoint), ("ask", quote?.ask)].map { name, value in
            TicketOption(
                id: name,
                title: t("ticket.word.\(name)"),
                disabledReason: value == nil ? phrases.text("No \(name) price right now.") : nil
            )
        }
    }

    func help(for field: OrderTicketField) -> String {
        switch field {
        case .limitPrice, .stopPrice, .triggerPrice:
            guard let price = price(in: field), let last = lastPrice else { return "" }
            let gap = price - last
            guard abs(gap) >= 0.005 else { return t("ticket.price.atLast") }
            return t(
                gap > 0 ? "ticket.price.aboveLast" : "ticket.price.belowLast",
                KeelFormat.priceDistance(abs(gap), near: last),
                KeelFormat.percent(abs(gap / last) * 100, signed: false)
            )
        case .initialStop:
            guard isModifying else { return draft.initialStop == nil ? t("ticket.price.followsQuote") : "" }
            let rises = draft.menuEntryId == .trailingMarketIfTouched ? isBuying : !isBuying
            return t(rises ? "ticket.price.movesUp" : "ticket.price.movesDown")
        case .priceCap:
            return t(isBuying ? "ticket.price.capBuy" : "ticket.price.capSell")
        default:
            return ""
        }
    }

    /// What is wrong with a field: typed text that cannot be read, or a value the order cannot have.
    func error(for field: OrderTicketField) -> String? {
        if let typed = fieldErrors[field] { return typed }
        let name: String
        switch field {
        case .size: name = "qty"
        case .displaySize: name = "iceberg"
        default: name = field.rawValue
        }
        return metrics.fieldProblems.first { $0.field == name }.map { phrases.text($0.text) }
    }

    private var hasPriceProblem: Bool {
        priceFields.contains { error(for: $0) != nil }
    }

    // MARK: - Stop and Target

    public var bracket: TicketBracketSection {
        let isOn = draft.hasBracket
        var outcome: [String] = []
        if let risk = metrics.riskDollars {
            outcome.append(t("ticket.bracket.atStop", KeelFormat.usd(-abs(risk))))
        }
        if let reward = metrics.rewardDollars {
            let gain = KeelFormat.usd(abs(reward), signed: true)
            outcome.append(metrics.rMultiple.map { t("ticket.bracket.atTargetMultiple", gain, KeelFormat.decimal($0, decimals: 1)) }
                ?? t("ticket.bracket.atTarget", gain))
        }
        return TicketBracketSection(
            title: t("ticket.bracket.title"),
            isOn: isOn,
            disabledReason: isOn && !isModifying ? nil : bracketReason,
            fields: isOn ? [.bracketStop, .bracketTarget].map(priceField) : [],
            outcomeText: isOn && !hasPriceProblem ? outcome.joined(separator: " \u{00B7} ") : "",
            linkText: isOn ? withStopLimitNote(t("ticket.bracket.linked")) : ""
        )
    }

    /// The limit that is sent with an attached stop; nil when the stop is sent without one (Settings > Trading).
    var attachedStopLimit: Double? {
        draft.hasBracket && environment.settings.defaultBracketStopType == .stopLimit ? draft.bracketStopPrice : nil
    }

    /// `sentence`, and after it what an attached stop limit cannot promise.
    func withStopLimitNote(_ sentence: String) -> String {
        phrases.together([sentence, attachedStopLimitNote].compactMap(\.self), isFullWidth: localizer.language == .simplifiedChinese)
    }

    /// What an attached stop limit cannot promise: beyond its limit it waits, however far the price goes.
    var attachedStopLimitNote: String? {
        attachedStopLimit.map { t(isBuying ? "review.bracket.unfilledBelow" : "review.bracket.unfilledAbove", phrases.price($0)) }
    }

    // MARK: - Time in Force

    /// What a time in force means. A day order sent after the close ends with the session of another day.
    public func timeInForceHelp(_ id: String) -> String {
        guard id == TimeInForce.day.rawValue else { return t("ticket.tif.note.\(id)") }
        let day = environment.schedule.workingDay(for: draft.isCombo ? .regular : draft.fillingHours, from: environment.now)
        return phrases.onItsDay("ticket.tif.note.DAY", day, seenFrom: environment.now)
    }

    public var timeInForce: TicketTimeInForceSection {
        var tifs: [TimeInForce] = [.day, .gtc, .ioc, .gtd]
        if isOption { tifs.append(.fok) }
        if !tifs.contains(draft.tif) { tifs.append(draft.tif) }
        let note = draft.tif == .opg
            ? t("ticket.tif.openingLine", draft.menuEntryId.map(phrases.typeLabel) ?? draft.orderType)
            : timeInForceHelp(draft.tif.rawValue)
        return TicketTimeInForceSection(
            options: tifs.map { tif in
                TicketOption(
                    id: tif.rawValue,
                    title: tif.rawValue,
                    isSelected: tif == draft.tif,
                    disabledReason: tif == draft.tif ? nil : metrics.validation.inert.tifs[tif].map(phrases.text)
                )
            },
            note: note,
            datesTitle: draft.tif == .gtd ? t("ticket.tif.dates") : "",
            dates: draft.tif == .gtd
                ? goodTillDates.map {
                    TicketDateOption(
                        date: $0,
                        title: phrases.day($0),
                        weekday: phrases.weekday($0),
                        dayOfMonth: String($0.day),
                        isSelected: $0 == goodTillDate
                    )
                }
                : [],
            datesNote: draft.tif == .gtd ? datesNote : ""
        )
    }

    /// The months of the days on offer, and what the date means.
    private var datesNote: String {
        let months = [goodTillDates.first, goodTillDates.last].compactMap { $0.map(phrases.month) }
        guard let first = months.first, let last = months.last else { return t("ticket.ui.gtdEndNote") }
        return first == last
            ? t("ticket.tif.datesNote", first, t("ticket.ui.gtdEndNote"))
            : t("ticket.tif.datesNoteTwoMonths", first, last, t("ticket.ui.gtdEndNote"))
    }

    // MARK: - Trading Hours

    public var hours: TicketHoursSection {
        let schedule = environment.schedule
        let now = environment.now
        let validation = metrics.validation
        let offered = isModifying ? [draft.tradingHours] : validation.offeredHoursChoices
        let reasons = offered.map { $0 == draft.tradingHours ? nil : validation.inert.hours[$0].map(phrases.text) }
        // The bar is that of the day in which the order works, or of its auction.
        let day = OrderDescriber.auctionTiming(of: draft, schedule: schedule, now: now)?.tradeDate
            ?? schedule.workingDay(for: draft.fillingHours, from: now)
        let rows = offered.enumerated().map { index, choice -> TicketHoursRow in
            let reason = reasons[index]
            let repeatsBelow = index + 1 < offered.count && reason != nil && reasons[index + 1] == reason
            return TicketHoursRow(
                id: choice,
                title: phrases.hoursLabel(choice),
                detail: repeatsBelow ? "" : reason ?? (isOption ? optionHoursText(choice) : ""),
                isSelected: choice == draft.tradingHours,
                disabledReason: reason,
                help: reason ?? phrases.text(schedule.hint(for: choice, on: schedule.workingDay(for: choice, from: now))),
                bar: phrases.coverageBar(of: draft, hours: choice, schedule: schedule, now: now)
            )
        }
        var notices = validation.problems.filter { $0.field == "hours" }
            .map { TicketNotice(phrases.text($0.text), isRefusal: true) }
        notices += validation.warnings.filter { $0.id == "hours" || $0.id == "W10" }
            .map { TicketNotice(phrases.text($0.text)) }
        if isOption, !schedule.hasExtendedSessions {
            notices.append(TicketNotice(phrases.text(HoursSentences.optionsRegularOnly)))
        }
        if isModifying {
            notices.append(TicketNotice(phrases.text(HoursSentences.workingOrderKeepsHours)))
        }
        // A stock that is not traded 24/7 has its reason as the problem; the status does not say it a second time.
        let timing = OrderDescriber.timing(of: draft, schedule: schedule, now: now).sentence
        let status = environment.statusInHalt(phrases.text(timing), of: timing)
        return TicketHoursSection(
            title: t("ticket.hours.title"),
            tradeDateText: t("ticket.hours.tradeDate", phrases.day(day)),
            shortTradeDateText: phrases.day(day),
            closesEarlyText: schedule.isHalfDay(day) ? t("ticket.hours.closesEarly") : nil,
            rows: isOption && !schedule.hasExtendedSessions ? [] : rows,
            bar: isOption ? nil : phrases.coverageBar(of: draft, hours: draft.tradingHours, schedule: schedule, now: now),
            status: notices.contains { $0.text == status } ? "" : status,
            notices: notices.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
        )
    }

    /// `"7:30 AM – 4:15 PM ET"`: the hours of this option contract on the day in which the order works.
    private func optionHoursText(_ choice: TradingHoursChoice) -> String {
        let (schedule, now) = (environment.schedule, environment.now)
        let workingDay = schedule.workingDay(for: choice, from: now)
        let covered = schedule.coverage(for: choice, tradeDate: workingDay, now: now).segments.filter(\.isCovered)
        guard let first = covered.first, let last = covered.last else { return "" }
        let loc = environment.localizer
        if loc.clock.isDefault {
            return t("ticket.hours.span", first.startLabel, last.endLabel)
        }
        let startInstant = first.startInstant ?? workingDay.easternDate(minuteOfDay: first.startMinute)
        let endInstant = last.endInstant ?? workingDay.easternDate(minuteOfDay: last.endMinute)
        return loc.clock.spanWithZone(from: startInstant, to: endInstant, isChinese: loc.isChinese)
    }

    // MARK: - More From IB

    public var more: TicketMoreSection {
        let inert = metrics.validation.inert
        let adaptiveIsOn = draft.algoStrategy != nil
        let condition = draft.cancelCondition ?? draft.conditions.first
        let conditionReason = draft.cancelCondition == nil ? inert.sendCondition : inert.cancelCondition
        return TicketMoreSection(
            header: moreHeader,
            isOpen: isMoreFromIBOpen,
            adaptiveIsOn: adaptiveIsOn,
            adaptiveReason: inert.algo.map { phrases.text($0) + (adaptiveIsOn ? " " + t("ticket.more.adaptiveRemove") : "") },
            priorities: adaptiveIsOn
                ? AdaptivePriority.allCases.map {
                    TicketOption(id: $0.rawValue, title: t("ticket.priority.\($0.rawValue)"), isSelected: $0 == draft.adaptivePriority)
                }
                : [],
            conditionText: condition.map {
                t(
                    draft.cancelCondition == nil ? "ticket.condition.sendOnlyWhen" : "ticket.condition.cancelIfText",
                    phrases.condition($0, isCancel: draft.cancelCondition != nil)
                )
            } ?? t("ticket.condition.none"),
            conditionNote: condition == nil ? "" : t(draft.cancelCondition == nil ? "ticket.condition.heldNote" : "ticket.condition.cancelNote"),
            conditionReason: condition == nil ? nil : conditionReason.map(phrases.text),
            hasCondition: condition != nil,
            editor: conditionEditor.map(editorSection),
            goodAfter: goodAfterField(reason: inert.goodAfterTime),
            displaySize: moreField(.displaySize, help: displaySizeHelp, reason: inert.iceberg),
            adjustment: [
                moreField(.adjustTrigger, help: "", reason: inert.adjustableStop),
                moreField(.adjustStop, help: "", reason: inert.adjustableStop)
            ],
            adjustmentNote: adjustmentNote,
            triggerText: triggerText
        )
    }

    private var moreHeader: String {
        let set = metrics.validation.moreFromIBSetCount
        let misfits = metrics.validation.moreFromIBMisfitCount
        guard set > 0 else { return t("ticket.more.title") }
        return misfits > 0
            ? t("ticket.more.titleMisfit", String(set), String(misfits))
            : t("ticket.more.titleSet", String(set))
    }

    /// `Good after` in `More from IB`: shows chosen zone & format, zone/weekday tag beside the box, and NY reference line below when not in New York time (`TIME.md` §5, A162).
    private func goodAfterField(reason: String?) -> TicketFieldState {
        let loc = environment.localizer
        let shownClock = loc.clock
        let tradeDate = environment.schedule.tradeDate(at: environment.now)
        let help: String
        if shownClock.isNewYork {
            help = t("ticket.more.goodAfterHelp")
        } else {
            help = loc.format("time.ticket.more.goodAfterHelp", loc.clockZoneName, phrases.shortDay(tradeDate))
        }
        var field = moreField(.goodAfterTime, help: help, reason: reason)
        if let raw = draft.goodAfterTime, !raw.isEmpty,
           let resolved = TypedTime.resolved(easternText: raw, in: shownClock, now: environment.now) {
            let localNowDate = shownClock.wallTime(of: environment.now).date
            if !shownClock.isNewYork && resolved.date != localNowDate {
                field.trailingLabel = "\(loc.shortWeekday(resolved.date.weekday)) \(loc.clockZoneName)"
            } else {
                field.trailingLabel = loc.clockZoneName
            }
            if !shownClock.isNewYork {
                field.referenceNote = loc.formattedNewYorkReference(for: resolved.moment)
            }
        } else {
            field.trailingLabel = loc.clockZoneName
        }
        return field
    }

    /// A field of this group. A value that is set but does not fit stays editable, so that it can be removed.
    private func moreField(_ field: OrderTicketField, help: String, reason: String?) -> TicketFieldState {
        let text = typedText[field] ?? storedText(for: field)
        return TicketFieldState(
            id: field,
            label: label(for: field),
            text: text,
            help: fieldNotes[field] ?? help,
            error: error(for: field) ?? (text.isEmpty ? nil : reason.map(phrases.text)),
            lockedReason: lockedReason(for: field) ?? (text.isEmpty ? reason.map(phrases.text) : nil)
        )
    }

    private var displaySizeHelp: String {
        draft.displaySize.map {
            t($0 == 1 ? "ticket.more.displayShowsOne" : "ticket.more.displayShows", KeelFormat.integer($0))
        } ?? t("ticket.more.displayBlank")
    }

    private var adjustmentNote: String {
        // Beside an error the sentence would describe a stop that IBKR never takes.
        let fields: [OrderTicketField] = [.adjustTrigger, .adjustStop]
        guard !fields.contains(where: { error(for: $0) != nil }) else { return "" }
        if let trigger = draft.adjustableStop?.triggerPrice, let stop = draft.adjustableStop?.adjustedStopPrice {
            return t(TradingPhrases.adjustmentKey(draft.menuEntryId, "ticket.more.adjustNote"), phrases.price(trigger), phrases.price(stop))
        }
        return t("ticket.more.adjustBlank")
    }

    private var triggerText: String? {
        switch draft.menuEntryId {
        case .stop, .stopLimit, .trailingStop, .trailingStopLimit, .trailingMarketIfTouched, .marketIfTouched, .limitIfTouched:
            return t("ticket.more.triggerOn", phrases.text(
                isOption ? "Double bid/ask (IBKR default for options)" : "Last (IBKR default for stocks)"
            ))
        default:
            return nil
        }
    }

    private func editorSection(_ editor: TicketConditionEditor) -> TicketConditionEditorSection {
        let inert = metrics.validation.inert
        let problem = conditionProblem(editor)
        let last = conditionQuote(editor.symbolText)?.last
        let hasPrice = editor.hadPrice == true || !editor.priceText.allSatisfy(\.isWhitespace) || conditionContract(editor.symbolText) == nil
        return TicketConditionEditorSection(
            kinds: TicketConditionEditor.Kind.allCases.map { kind in
                TicketOption(
                    id: kind.rawValue,
                    title: t("ticket.condition.kind.\(kind.rawValue)"),
                    isSelected: kind == editor.kind,
                    disabledReason: (kind == .sendOnlyWhen ? inert.sendCondition : inert.cancelCondition).map(phrases.text)
                )
            },
            operators: [OrderConditionOperator.above, .below].map {
                TicketOption(
                    id: $0.rawValue,
                    title: t($0 == .above ? "ticket.condition.above" : "ticket.condition.below"),
                    isSelected: $0 == editor.operator
                )
            },
            symbolText: editor.symbolText,
            priceText: editor.priceText,
            // A price that is still to be typed is no mistake: the button says what is missing.
            note: problem.flatMap { hasPrice ? TicketNotice($0, isRefusal: !isLookingUpCondition(editor)) : nil }
                ?? TicketNotice(last.map { t("ticket.condition.last", phrases.price($0)) } ?? ""),
            commitReason: problem
        )
    }

    // MARK: - Footer

    public var footer: TicketFooterSection {
        var notices = blockingProblems.map { TicketNotice($0, isRefusal: true) }
        if !hasPriceProblem {
            notices += metrics.problems.filter(Self.isLeftToIB).map { TicketNotice(phrases.text($0)) }
            notices += metrics.warnings.map { TicketNotice(phrases.text($0.text), isInformation: $0.level == .info) }
        }
        return TicketFooterSection(
            title: t(isModifying ? "ticket.impact.change" : "ticket.impact.title"),
            cells: isModifying ? [] : impactCells,
            changes: changes,
            emptyText: isModifying && patch.isEmpty ? t("ticket.modify.noChange") : "",
            sentence: hasPriceProblem ? "" : phrases.sentence(
                for: draft,
                quantity: Decimal(metrics.shares),
                quote: environment.quote,
                rule: environment.priceIncrementRule,
                schedule: environment.schedule,
                now: environment.now,
                wording: environment.settings.orderWording
            ),
            notices: notices.reduce(into: []) { if !$0.contains($1) { $0.append($1) } },
            reviewTitle: t(isModifying ? "ticket.action.reviewChange" : "ticket.action.review"),
            reviewDisabledReason: reviewDisabledReason,
            isReasonAtField: isRiskWithoutStop && fieldErrors[.size] == nil && reviewDisabledReason == error(for: .size),
            clearTitle: isModifying ? nil : t("ticket.action.clear"),
            discardTitle: isModifying ? t("ticket.action.discardChange") : nil
        )
    }

    /// Buying power is IB's to judge: its preview answers, so the ticket only says it (`core.js` `openRv`).
    private static func isLeftToIB(_ problem: String) -> Bool {
        problem == TicketCalculator.insufficientBuyingPowerMessage
    }

    private var blockingProblems: [String] {
        let fieldTexts = Set(metrics.fieldProblems.map(\.text))
        return metrics.problems
            .filter { !Self.isLeftToIB($0) && !fieldTexts.contains($0) }
            .map(phrases.text)
    }

    /// Why the order cannot be reviewed yet; nil when it can. First the app, then the account, then the fields.
    public var reviewDisabledReason: String? {
        if !environment.gate.isAllowed { return environment.gate.reason }
        if let reason = environment.ineligibilityReason { return t("ticket.fact.ineligible", reason) }
        let shown: [OrderTicketField] = [.size] + priceFields
            + (draft.hasBracket ? [.bracketStop, .bracketTarget] : [])
            + [.goodAfterTime, .displaySize, .adjustTrigger, .adjustStop]
        for field in shown {
            guard let problem = error(for: field) else { continue }
            return field == .size ? problem : t("ticket.fieldProblem", label(for: field), problem)
        }
        if let modifiedOrder {
            if patch.isEmpty { return t("ticket.modify.noChange") }
            if Decimal(draft.quantity) <= modifiedOrder.filledQuantity {
                return phrases.text("The quantity must be more than the \(KeelFormat.quantity(modifiedOrder.filledQuantity)) already filled.")
            }
        }
        return blockingProblems.first
    }

    /// Keel's range, until IBKR's figure takes its place in the review.
    private var commissionText: String { phrases.commission(metrics.commission.low, metrics.commission.high) }

    private var impactCells: [TicketImpactCell] {
        let isUnknown = hasPriceProblem || metrics.shares == 0
        func cell(_ id: String, _ value: String, _ detail: String = "", tone: TradingTone = .neutral) -> TicketImpactCell {
            TicketImpactCell(
                id: id,
                title: t("ticket.impact.\(id)"),
                value: isUnknown ? KeelFormat.emDash : value,
                detail: isUnknown ? "" : detail,
                tone: isUnknown ? .neutral : tone,
                isLater: !isUnknown && value == t("ticket.impact.inReview")
            )
        }
        let after = metrics.positionAfter
        let afterText = isOption
            ? "\(KeelFormat.quantity(after.quantity)) \(t(abs(after.quantity) == 1 ? "ticket.word.contract" : "ticket.word.contracts"))"
            : "\(KeelFormat.quantity(after.quantity)) \(draft.contract.symbol)"
        var cells = [
            cell("amount", KeelFormat.usd(metrics.notional), isOption
                ? "\(phrases.price(metrics.price)) \u{00D7} \(draft.contract.multiplier) \u{00D7} \(KeelFormat.integer(metrics.shares))"
                : t("ticket.impact.ofNetLiquidation", environment.account.netLiquidation > 0
                    ? KeelFormat.percent(metrics.percentOfNetLiquidation, decimals: 1, signed: false) : KeelFormat.emDash)),
            cell("position", after.quantity == 0 ? t("ticket.impact.flat") : afterText,
                 after.quantity == 0 ? "" : t("ticket.impact.average", KeelFormat.price(after.averagePrice, isOption: isOption)))
        ]
        if isOption {
            if !isBuying, after.quantity < 0 {
                cells.append(cell("margin", t("ticket.impact.inReview"), environment.previewName))
            } else {
                cells.append(cell("buyingPower", KeelFormat.decimal(metrics.buyingPowerAfter)))
            }
            let rate = TicketCalculator.optionCommissionPerContract
            cells.append(cell(
                "commission", commissionText, t("ticket.impact.perContract", KeelFormat.usd(rate.low), KeelFormat.usd(rate.high))
            ))
            return cells
        }
        cells.append(cell("buyingPower", KeelFormat.decimal(metrics.buyingPowerAfter)))
        if let risk = metrics.riskDollars {
            cells.append(cell(
                "loss",
                KeelFormat.usd(-abs(risk)),
                attachedStopLimit.map { t("ticket.impact.stopLimit", phrases.price(draft.bracketStopPrice ?? $0), phrases.price($0)) }
                    ?? metrics.distanceToStopPercent.map { t("ticket.impact.away", KeelFormat.percent(abs($0), signed: false)) } ?? "",
                tone: .down
            ))
        }
        if let reward = metrics.rewardDollars {
            cells.append(cell(
                "gain",
                KeelFormat.usd(abs(reward), signed: true),
                metrics.rMultiple.map { "\(KeelFormat.decimal($0, decimals: 1)) R" } ?? "",
                tone: .up
            ))
        }
        cells.append(cell("commission", commissionText))
        cells.append(cell("margin", KeelFormat.signed(metrics.marginChange), t("phrase.estimate")))
        return cells
    }

    // MARK: - Option Quote

    /// The left pane of an option ticket, in place of the order book.
    public var optionQuote: TicketOptionQuoteSection? {
        isOption ? TicketOptionQuoteSection(of: environment.quote, contract: draft.contract, phrases: phrases, localizer: localizer) : nil
    }

    // MARK: - Chart

    /// The draft's lines and zones on the chart. A line that can be dragged moves its field, and the field moves the line.
    /// A line whose field holds text that is no price: the last good price is not what the field says.
    private func isUnread(_ line: TicketChartLineId) -> Bool {
        let fields: [OrderTicketField] = switch line {
        case .entry: [.limitPrice, .stopPrice, .triggerPrice]
        case .trigger: [.stopPrice, .triggerPrice]
        case .limit: [.limitPrice, .limitOffset]
        case .priceCap: [.priceCap]
        case .trailing: [.trailing, .initialStop]
        case .bracketStop: [.bracketStop]
        case .bracketTarget: [.bracketTarget]
        case .marker: []
        }
        return fields.contains { fieldErrors[$0] != nil }
    }

    /// What the chart says in place of a line whose field is empty or cannot be read: the same words as under the field.
    private var missingPriceNote: String? {
        priceFields.first { error(for: $0) != nil && (fieldErrors[$0] != nil || storedText(for: $0).isEmpty) }.flatMap(error)
    }

    public var chart: TicketChartSection {
        guard !isOption else {
            return TicketChartSection(lines: [], zones: [], cornerNote: t("ticket.chart.optionNote"))
        }
        let levels = metrics.levels
        let quantity = KeelFormat.integer(metrics.shares)
        var lines: [TicketChartLine] = []
        var zones: [TicketChartZone] = []
        func add(_ id: TicketChartLineId, _ price: Double?, _ key: String, _ arguments: [String], help: String? = nil) {
            guard let price, price > 0, price.isFinite, !isUnread(id) else { return }
            lines.append(TicketChartLine(
                id: id,
                price: price,
                label: localizer.format("ticket.chart.\(key)", arguments: arguments),
                side: draft.side,
                isDraggable: help != nil,
                help: help ?? t("ticket.chart.markHelp")
            ))
        }
        /// Every line of the draft begins with its side: since `A209` no colour says it.
        func entryKey(_ name: String) -> String { "\(name).\(isBuying ? "buy" : "sell")" }
        func drag(_ name: String) -> String { t("ticket.chart.drag", t("ticket.chart.drag.\(name)")) }

        switch draft.menuEntryId {
        case .limit, .limitOnOpen, .limitOnClose:
            let key = draft.menuEntryId == .limit ? "limit" : draft.menuEntryId == .limitOnOpen ? "limitOnOpen" : "limitOnClose"
            add(.entry, draft.limitPrice, entryKey(key), [phrases.price(draft.limitPrice ?? 0), quantity], help: drag("limit"))
        case .market, .marketToLimit:
            add(.marker, levels.referencePrice, entryKey("market"), [phrases.price(levels.referencePrice)])
        case .midPrice:
            add(.marker, levels.midpoint, entryKey("midpoint"), [KeelFormat.price(levels.midpoint, isOption: isOption)])
            add(.priceCap, draft.priceCap, entryKey("cap"), [phrases.price(draft.priceCap ?? 0)], help: drag("cap"))
        case .stop:
            add(.entry, draft.stopPrice, entryKey("stop"), [phrases.price(draft.stopPrice ?? 0), quantity], help: drag("stop"))
        case .stopLimit:
            add(.trigger, draft.stopPrice, entryKey("stop"), [phrases.price(draft.stopPrice ?? 0), quantity], help: drag("stop"))
            add(.limit, draft.limitPrice, entryKey("limitPart"), [phrases.price(draft.limitPrice ?? 0)], help: drag("limit"))
        case .marketIfTouched:
            add(.entry, draft.triggerPrice, entryKey("touched"), [phrases.price(draft.triggerPrice ?? 0), quantity], help: drag("trigger"))
        case .limitIfTouched:
            add(.trigger, draft.triggerPrice, entryKey("touched"), [phrases.price(draft.triggerPrice ?? 0), quantity], help: drag("trigger"))
            add(.limit, draft.limitPrice, entryKey("limitPart"), [phrases.price(draft.limitPrice ?? 0)], help: drag("limit"))
        case .trailingStop, .trailingStopLimit, .trailingMarketIfTouched:
            if let start = levels.start, let last = lastPrice, !isUnread(.trailing) {
                let isTouched = draft.menuEntryId == .trailingMarketIfTouched
                let key = isTouched ? (start > last ? "trailingTriggerAbove" : "trailingTriggerBelow") : "trailingStop"
                add(.trailing, start, entryKey(key), [phrases.price(start), phrases.distance(draft.trailing)], help: t("ticket.chart.dragTrail"))
                zones.append(TicketChartZone(kind: .trail, lowPrice: min(start, last), highPrice: max(start, last), label: ""))
                if draft.menuEntryId == .trailingStopLimit {
                    add(.limit, levels.limit, entryKey("limitPart"), [phrases.price(levels.limit ?? 0)], help: drag("limitOffset"))
                }
            }
        case .relative:
            let sign = isBuying ? "+" : KeelFormat.minusSign
            let offset = phrases.distance(TrailingDistance(mode: draft.offsetMode, value: draft.offsetValue ?? 0))
            add(.marker, levels.peg, isBuying ? "relativeBid" : "relativeAsk", ["\(sign) \(offset)", phrases.price(levels.peg ?? 0)])
            add(.priceCap, draft.priceCap, entryKey("cap"), [phrases.price(draft.priceCap ?? 0)], help: drag("cap"))
        case .snapToMidpoint, .snapToMarket:
            add(.marker, levels.peg, entryKey("snap"), [phrases.price(levels.peg ?? 0)])
        case .marketOnOpen, .marketOnClose, nil:
            break
        }

        // Without the price of the entry there is nothing at stake yet that could be counted.
        let hasEntry = !isUnread(.entry) && !isUnread(.trailing)
            && !TicketCalculator.reducesPosition(side: draft.side, held: environment.heldQuantity)
        if draft.hasBracket, metrics.price > 0 {
            let entry = metrics.price
            if let stop = draft.bracketStopPrice, stop > 0, !isUnread(.bracketStop) {
                let loss = (hasEntry ? metrics.riskDollars : nil).map { KeelFormat.usd(-abs($0), decimals: 0) } ?? KeelFormat.emDash
                add(.bracketStop, stop, "bracketStop", [phrases.price(stop), loss], help: drag("stop"))
                if hasEntry { zones.append(TicketChartZone(kind: .loss, lowPrice: min(entry, stop), highPrice: max(entry, stop), label: loss)) }
            }
            if let target = draft.bracketTargetPrice, target > 0, !isUnread(.bracketTarget) {
                let gain = (hasEntry ? metrics.rMultiple : nil).map { "+\(KeelFormat.decimal($0, decimals: 1)) R" }
                    ?? (hasEntry ? metrics.rewardDollars : nil).map { KeelFormat.usd(abs($0), decimals: 0, signed: true) } ?? KeelFormat.emDash
                add(.bracketTarget, target, "bracketTarget", [phrases.price(target), gain], help: drag("target"))
                if hasEntry { zones.append(TicketChartZone(kind: .gain, lowPrice: min(entry, target), highPrice: max(entry, target), label: gain)) }
            }
        }
        let isAuctionPriced = draft.menuEntryId == .marketOnOpen || draft.menuEntryId == .marketOnClose
        return TicketChartSection(lines: lines, zones: zones, cornerNote: isAuctionPriced ? t("ticket.chart.auctionNote") : missingPriceNote)
    }
}

extension TicketOptionQuoteSection {
    init(of quote: Quote?, contract: Contract?, phrases: TradingPhrases, localizer: Localizer) {
        func row(_ id: String, _ value: String?) -> TicketImpactCell {
            TicketImpactCell(
                id: id, title: localizer.string("ticket.optionQuote.\(id)"), value: value ?? KeelFormat.emDash,
                detail: localizer.string("ticket.optionQuote.tip.\(id)"), tone: .neutral
            )
        }
        let volatility = quote?.greeks?.impliedVolatility ?? quote?.optionImpliedVolatility
        self.init(
            rows: [
                row("bid", quote?.bid.map(phrases.price)),
                row("ask", quote?.ask.map(phrases.price)),
                row("mid", quote?.midpoint.map(phrases.price)),
                row("last", quote?.last.map(phrases.price)),
                row("volume", quote?.volume.map { KeelFormat.integer($0) }),
                row("openInterest", quote?.openInterest.map { KeelFormat.integer($0) }),
                row("volatility", volatility.map { KeelFormat.percent($0 * 100, decimals: 1, signed: false) }),
                row("delta", quote?.greeks?.delta.map { KeelFormat.decimal($0) })
            ],
            note: contract?.isAdjustedOption == true
                ? localizer.format("ticket.optionQuote.noteAdjusted", KeelFormat.integer(contract?.multiplier ?? 100))
                : localizer.string("ticket.optionQuote.note")
        )
    }
}
