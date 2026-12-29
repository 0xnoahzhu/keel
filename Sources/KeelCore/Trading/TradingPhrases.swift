import Foundation
import Synchronization
import KeelDomain
import KeelStorage

/// Writes orders, hours and option contracts in the user's language (`RULES.md` rule 16, `ANSWERS.md`).
///
/// Two ways lead to a text. An order's sentence, title and conditions are written from the order's own values, one key
/// for each clause. The domain's explanations (why a choice is refused, what a field needs, when an order works) come as
/// finished English: `text(_:)` finds the key whose English text it is and fills the user's version with the same values.
/// Those keys have `fact` as their second part; words inside them have `term`. Text without a key is IB's own and stays
/// as it is.
public struct TradingPhrases: Sendable, Hashable {
    public let localizer: Localizer
    /// The calendar day the user reads this on: dates of another year show their year.
    public let today: TradeDate
    /// Exact reference instant when known, used to resolve relative words (`tomorrow`, `Ends at`) and DST offsets (`TIME.md`, A161).
    public let referenceInstant: Date?

    public init(localizer: Localizer = .english, today: TradeDate) {
        self.localizer = localizer
        self.today = today
        self.referenceInstant = nil
    }

    public init(localizer: Localizer = .english, now: Date) {
        self.localizer = localizer
        self.today = EasternWallTime(date: now).calendarDate
        self.referenceInstant = now
    }

    var isEnglish: Bool { localizer.language == .english }
    var needsConversion: Bool { !isEnglish || !localizer.clock.isDefault }
    var effectiveNow: Date { referenceInstant ?? today.easternDate(hour: 12, minute: 0) }

    func t(_ key: String, _ arguments: String...) -> String {
        localizer.format(key, arguments: arguments)
    }

    // MARK: - Figures

    /// The prices are those of an option contract: `0.45` instead of the `0.4500` of a share.
    public var isOption = false

    /// A price as Keel writes it everywhere.
    public func price(_ value: Double) -> String { KeelFormat.price(value, isOption: isOption) }

    private func price(_ value: Double, in draft: OrderDraft) -> String { KeelFormat.price(value, isOption: draft.isOption) }

    /// A part of a price: an offset, a difference, the net price of a combination. `0.10`, `0.0050`.
    public func offset(_ value: Double) -> String { KeelFormat.priceDistance(value) }

    /// `"3.69"` or `"2 %"`.
    public func distance(_ distance: TrailingDistance?) -> String {
        guard let distance else { return KeelFormat.decimal(0) }
        guard distance.mode == .percent else { return KeelFormat.priceDistance(distance.value) }
        var digits = KeelFormat.decimal(distance.value, decimals: 4)
        while digits.hasSuffix("0") { digits.removeLast() }
        if digits.hasSuffix(".") { digits.removeLast() }
        return "\(digits) %"
    }

    // MARK: - Days

    /// `"Fri, Dec 4"`.
    public func day(_ date: TradeDate) -> String {
        if isEnglish { return date.label(relativeToYear: today.year) }
        return formatted(date, date.year == today.year ? "EEEMMMd" : "EEEMMMdyyyy")
    }

    /// `"Dec 4"`.
    public func shortDay(_ date: TradeDate) -> String {
        if isEnglish { return date.year == today.year ? date.shortLabel : "\(date.shortLabel) \(date.year)" }
        return formatted(date, date.year == today.year ? "MMMd" : "MMMdyyyy")
    }

    /// `"Jan 15"` for the expiry of an option: the days that are left stand beside it, so the year comes only with one that is a year
    /// away or more, where the same month could be meant twice.
    public func expiryDay(_ date: TradeDate, daysLeft: Int) -> String {
        guard daysLeft < 365 else { return shortDay(date) }
        return isEnglish ? date.shortLabel : formatted(date, "MMMd")
    }

    /// `"Fri"`.
    public func weekday(_ date: TradeDate) -> String {
        isEnglish ? date.weekday.shortName : formatted(date, "EEE")
    }

    /// `"December 2026"`.
    public func month(_ date: TradeDate) -> String {
        formatted(date, "MMMMyyyy")
    }

    /// `"Dec 11 2026"`: the year too, without the day of the week.
    public func longDay(_ date: TradeDate) -> String {
        isEnglish ? "\(date.shortLabel) \(date.year)" : formatted(date, "MMMdyyyy")
    }

    /// A day (or weekend range) the domain wrote in English, in the user's words.
    public func dayText(_ label: String) -> String {
        if let range = WorkspaceDayNames(language: localizer.language).translatedChartRange(label) { return range }
        // The day of an order, `20261204`.
        if let date = TradeDate(yyyymmdd: label) { return day(date) }
        guard !isEnglish, let date = parsedDay(label) else { return label }
        let hasWeekday = Self.leadingWeekday(in: label) != nil
        // The English label left the year out because it is clear; so does the translation.
        if label.firstMatch(of: #/\d{4}/#) == nil { return formatted(date, hasWeekday ? "EEEMMMd" : "MMMd") }
        return hasWeekday ? day(date) : shortDay(date)
    }

    /// Reads `Fri, Dec 4`, `Dec 4`, `Dec 4 2027` or `20261204` (`A158`).
    /// - Explicit year: validated directly; if a weekday is also given it must match that exact date.
    /// - Weekday without year: nearest valid year to `today` (before or after) where that month/day falls on that weekday.
    /// - Neither weekday nor year: same year, or next year if more than 180 days in the past (used by GTD).
    public func parsedDay(_ label: String) -> TradeDate? {
        if let date = TradeDate(yyyymmdd: label) { return date }
        guard let match = label.wholeMatch(of: #/(?:([A-Z][a-z]{2}),? )?([A-Z][a-z]{2}) (\d{1,2})(?:,? (\d{4}))?/#),
              let month = Self.months.firstIndex(of: String(match.2)),
              let dayNumber = Int(match.3) else { return nil }
        let weekdayName = match.1.map(String.init)
        if let weekdayName, !Self.weekdays.contains(weekdayName) { return nil }

        if let year = match.4.flatMap({ Int($0) }) {
            guard let date = TradeDate(validatingYear: year, month: month + 1, day: dayNumber) else { return nil }
            if let weekdayName, date.weekday.shortName != weekdayName { return nil }
            return date
        }

        if let weekdayName {
            var best: (date: TradeDate, distance: Int)?
            for year in (today.year - 15)...(today.year + 15) {
                guard let candidate = TradeDate(validatingYear: year, month: month + 1, day: dayNumber),
                      candidate.weekday.shortName == weekdayName else { continue }
                let distance = abs(candidate.calendarDays(from: today))
                if best == nil || distance < best!.distance {
                    best = (candidate, distance)
                }
            }
            return best?.date
        }

        guard let sameYear = TradeDate(validatingYear: today.year, month: month + 1, day: dayNumber) else { return nil }
        return sameYear.calendarDays(from: today) < -180
            ? TradeDate(validatingYear: today.year + 1, month: month + 1, day: dayNumber)
            : sameYear
    }

    private static func leadingWeekday(in label: String) -> String? {
        guard let match = label.wholeMatch(of: #/([A-Z][a-z]{2}),? [A-Z][a-z]{2} \d{1,2}(?:,? \d{4})?/#) else { return nil }
        let name = String(match.1)
        return weekdays.contains(name) ? name : nil
    }

    /// `"7 days left"`.
    public func daysLeft(_ days: Int) -> String {
        if days <= 0 { return t("ticket.option.expiresToday") }
        return days == 1 ? t("ticket.option.dayLeft") : t("ticket.option.daysLeft", String(days))
    }

    private static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let weekdays: Set<String> = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
    private static let dayCache = Mutex<[String: String]>([:])

    /// A day through the system's formats for the language, with the digits 0 to 9 everywhere.
    private func formatted(_ date: TradeDate, _ template: String) -> String {
        let key = "\(localizer.language.rawValue)|\(template)|\(date.yyyymmdd)"
        if let cached = Self.dayCache.withLock({ $0[key] }) { return cached }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "\(localizer.language.localeIdentifier)@numbers=latn")
        formatter.timeZone = TradeDate.easternTimeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        let text = formatter.string(from: date.easternDate(hour: 12, minute: 0))
        Self.dayCache.withLock { $0[key] = text }
        return text
    }

    func weekdayName(_ english: String) -> String {
        guard !isEnglish, let offset = (0..<7).first(where: { today.addingCalendarDays($0).weekday.fullName == english }) else {
            return english
        }
        return formatted(today.addingCalendarDays(offset), "EEEE")
    }

    func shortWeekdayName(_ english: String) -> String {
        guard let offset = (0..<7).first(where: { today.addingCalendarDays($0).weekday.shortName == english }) else {
            return english
        }
        return formatted(today.addingCalendarDays(offset), "EEE")
    }

    // MARK: - Names

    public func typeLabel(_ type: OrderMenuEntryId) -> String {
        t("ticket.type.\(type)")
    }

    /// What the type does. A type that waits for a price says in which direction.
    public func typeNote(_ type: OrderMenuEntryId, side: OrderSide) -> String {
        let sided = "ticket.typeNote.\(type).\(side == .buy ? "buy" : "sell")"
        return Localizer.english.hasKey(sided) ? t(sided) : t("ticket.typeNote.\(type)")
    }

    public func hoursLabel(_ choice: TradingHoursChoice) -> String {
        t("hours.choice.\(choice.rawValue)")
    }

    /// `"NVDA"`, or `"NVDA Dec 11 185 Call"` for an option.
    public func contractName(_ contract: Contract, isPlural: Bool = false) -> String {
        guard let option = contract.option else { return contract.symbol }
        let key = "ticket.contract.\(option.right == .call ? "call" : "put")\(isPlural ? "s" : "")"
        return t(key, contract.symbol, expiryDay(option), option.strikeLabel)
    }

    /// `"NVDA Dec 11 2026 172.5 Put"`.
    public func contractNameWithYear(_ contract: Contract) -> String {
        guard let option = contract.option else { return contract.symbol }
        let day = isEnglish ? option.longExpiryLabel
            : TradeDate(yyyymmdd: option.expiry).map { formatted($0, "MMMdyyyy") } ?? option.expiry
        return t("ticket.contract.\(option.right == .call ? "call" : "put")", contract.symbol, day, option.strikeLabel)
    }

    /// The mark of the trading hours in the tables: `EXT` is a word in Chinese, `24/7` is the same everywhere.
    public func hoursMark(_ mark: String) -> String { mark == "EXT" ? t("orders.hours.extendedMark") : mark }

    /// `"NVDA Dec 11 185 C"`, as the lists write it.
    public func contractLabel(_ contract: Contract) -> String {
        guard let option = contract.option else { return contract.symbol }
        // One contract has one name in Chinese (A111): call and put are words there, in every place.
        guard isEnglish else { return contractName(contract) }
        return "\(contract.symbol) \(expiryDay(option)) \(option.strikeLabel) \(option.right.rawValue)"
    }

    /// Short numeric expiry date (`"12/11"` or `"1/15/27"` when year disambiguation is needed, `A195` round 3).
    public func shortOptionDate(_ expiry: String, includeYear: Bool = false) -> String {
        guard let date = TradeDate(yyyymmdd: expiry) else { return expiry }
        if includeYear {
            return "\(date.month)/\(date.day)/\(String(format: "%02d", date.year % 100))"
        }
        return "\(date.month)/\(date.day)"
    }

    /// Ordered option contract forms from full to most compact (`A195` rounds 2 & 3):
    /// full name, short right, short numeric date (`12/11` or `1/15/27`), and without date — always keeping symbol, strike, and right.
    public func contractNameForms(_ contract: Contract, includeYear: Bool = false) -> [String] {
        guard let option = contract.option else { return [contract.symbol] }
        let full = includeYear ? contractNameWithYear(contract) : contractName(contract)
        let shortDate = shortOptionDate(option.expiry, includeYear: includeYear)
        let shortRight: String
        let withShortDate: String
        let withoutDate: String
        if isEnglish {
            shortRight = includeYear
                ? "\(contract.symbol) \(option.longExpiryLabel) \(option.strikeLabel) \(option.right.rawValue)"
                : contractLabel(contract)
            withShortDate = "\(contract.symbol) \(shortDate) \(option.strikeLabel) \(option.right.rawValue)"
            withoutDate = "\(contract.symbol) \(option.strikeLabel) \(option.right.rawValue)"
        } else {
            shortRight = full
            let rightKey = option.right == .call ? "ticket.contract.call" : "ticket.contract.put"
            let cellRightKey = option.right == .call ? "portfolio.cell.call" : "portfolio.cell.put"
            withShortDate = t(rightKey, contract.symbol, shortDate, option.strikeLabel)
            withoutDate = "\(contract.symbol) \(option.strikeLabel) \(t(cellRightKey))"
        }
        return [full, shortRight, withShortDate, withoutDate]
    }

    private func expiryDay(_ option: OptionSpec) -> String {
        guard !isEnglish else { return option.shortExpiryLabel }
        return expiryDay(option.expiry)
    }

    /// `"Dec 11"` for an expiry as IB writes it, `20261211`.
    public func expiryDay(_ expiry: String) -> String {
        guard let date = TradeDate(yyyymmdd: expiry) else { return expiry }
        return isEnglish ? date.shortLabel : localizer.format("chart.day.short", String(date.month), String(date.day))
    }

    /// `"NVDA Dec 11 185 Call"`, or `"NVDA shares"` for the stock leg of a strategy.
    public func legName(_ leg: StrategyLeg) -> String {
        let symbol = leg.symbol ?? ""
        guard leg.kind == .option, let right = leg.right, let strike = leg.strike else { return t("review.combo.shares", symbol) }
        return t(
            right == .call ? "ticket.contract.call" : "ticket.contract.put",
            symbol, expiryDay(leg.expiryId ?? ""), OptionSpec.formatStrike(strike)
        )
    }

    /// The name of a combination: a template of the strategy builder, or what the user's order carries.
    public func comboName(_ name: String?) -> String {
        guard let name, !name.isEmpty else { return t("ticket.combo.combination") }
        if let closed = ClosingStrategyName.strategy(in: name) { return t("options.closing", comboName(closed)) }
        guard let template = StrategyTemplateId.allCases.first(where: { $0.name == name }) else { return name }
        return t("options.template.\(template.rawValue)")
    }

    /// The trade-date bar with session names and tooltips in the user's language.
    public func coverageBar(_ bar: CoverageBar) -> TicketCoverageBar {
        let names = PhraseBook(localizer: localizer)
        if localizer.clock.isDefault {
            return TicketCoverageBar(
                segments: bar.segments.map { segment in
                    TicketCoverageBar.Segment(
                        kind: segment.kind,
                        title: names.sessionName(segment.kind),
                        shortTitle: names.shortSessionName(segment.kind),
                        from: segment.from,
                        to: segment.to,
                        isCovered: segment.isCovered,
                        help: t(segment.isCovered || segment.kind == .closed ? "ticket.hours.segment" : "ticket.hours.segmentLeftOut", names.sessionName(segment.kind), names.sessionEdge(segment.startLabel), names.sessionEdge(segment.endLabel))
                    )
                },
                ticks: bar.ticks.map { $0.naming { shortWeekdayName($0.shortName) } },
                nowPosition: bar.nowPosition,
                nowLabel: t("ticket.hours.now")
            )
        }
        let clock = localizer.clock
        return TicketCoverageBar(
            segments: bar.segments.map { segment in
                let startInstant = segment.startInstant ?? segmentInstant(bar.tradeDate, minute: segment.startMinute, label: segment.startLabel)
                let endInstant = segment.endInstant ?? segmentInstant(bar.tradeDate, minute: segment.endMinute, label: segment.endLabel)
                let spanText = localizer.formattedTimeRange(
                    from: startInstant,
                    to: endInstant,
                    includeWeekdaysIfDifferent: segment.kind == .weekend
                )
                return TicketCoverageBar.Segment(
                    kind: segment.kind,
                    title: names.sessionName(segment.kind),
                    shortTitle: names.shortSessionName(segment.kind),
                    from: segment.from,
                    to: segment.to,
                    isCovered: segment.isCovered,
                    help: t(
                        segment.isCovered || segment.kind == .closed ? "time.ticket.hours.segment" : "time.ticket.hours.segmentLeftOut",
                        names.sessionName(segment.kind),
                        spanText
                    )
                )
            },
            ticks: bar.ticks.map { tick in
                let instant = tick.instant ?? segmentInstant(bar.tradeDate, minute: tick.minuteOfDay, label: tick.label)
                let label = clock.tick(of: instant, showWeekday: tick.weekday != nil, weekday: localizer.shortWeekday)
                return tick.withLabel(label)
            },
            nowPosition: bar.nowPosition,
            nowLabel: t("ticket.hours.now")
        )
    }

    /// The bar of an order: of the day in which it works (`A101`), or for an order for an auction the day of the auction, which alone is
    /// marked.
    public func coverageBar(of draft: OrderDraft, hours chosen: TradingHoursChoice, schedule: SessionSchedule, now: Date) -> TicketCoverageBar {
        let hours = chosen.filling(draft.orderType)
        guard let auction = OrderDescriber.auctionTiming(of: draft, schedule: schedule, now: now) else {
            return coverageBar(schedule.coverage(for: hours, tif: draft.tif, tradeDate: schedule.workingDay(for: hours, from: now), now: now))
        }
        let day = schedule.coverage(for: hours, tif: draft.tif, tradeDate: auction.tradeDate, now: now)
        guard let regular = day.segments.first(where: { $0.kind == .regular }) else { return coverageBar(day) }
        let bar = coverageBar(day)
        return TicketCoverageBar(
            segments: bar.segments.map { .init(kind: $0.kind, title: $0.title, shortTitle: $0.shortTitle, from: $0.from, to: $0.to, isCovered: false, help: $0.help) },
            ticks: bar.ticks, nowPosition: bar.nowPosition, nowLabel: bar.nowLabel,
            auctionPosition: auction.kind == .opening ? regular.from : regular.to
        )
    }

    /// `"Fri 8:00 PM"` with its day in the user's language; a time alone stays.
    private func edge(_ english: String) -> String {
        guard let match = english.wholeMatch(of: #/(Sun|Mon|Tue|Wed|Thu|Fri|Sat)( \d{1,2}(?::\d{2})? [AP]M)?/#) else { return english }
        return "\(shortWeekdayName(String(match.1)))\(match.2 ?? "")"
    }

    // MARK: - Orders in Words

    /// `"Buy limit 184.00"`, `"Sell trailing stop 2 %"`.
    public func title(of draft: OrderDraft, quote: Quote? = nil, rule: PriceIncrementRule? = nil) -> String {
        guard !draft.isCombo else {
            return t(draft.side == .buy ? "ticket.title.buy" : "ticket.title.sell", "\(draft.contract.symbol) \(comboName(draft.comboName))")
        }
        return t(draft.side == .buy ? "ticket.title.buyType" : "ticket.title.sellType", shortWhat(draft, quote: quote, rule: rule))
    }

    private func shortWhat(_ draft: OrderDraft, quote: Quote?, rule: PriceIncrementRule? = nil) -> String {
        switch draft.menuEntryId {
        case .stopLimit: t("ticket.what.stopLimitShort", price(draft.limitPrice ?? 0, in: draft))
        case .trailingStop: t("ticket.what.trailingStopShort", distance(draft.trailing))
        default: what(draft, quote: quote, rule: rule)
        }
    }

    // MARK: - Notifications About Orders

    /// `"Buy limit 184.00 \u{00D7} 100 NVDA placed"`, `"Order rejected \u{00B7} Sell 50 AAPL stop 220.00"`.
    public func title(of notice: OrderNotice) -> String {
        let draft = notice.draft
        let count = KeelFormat.quantity(notice.quantity)
        let key: String
        switch notice.news {
        case .rejected:
            let name = draft.isCombo ? "\(draft.contract.symbol) \(comboName(draft.comboName))" : contractLabel(draft.contract)
            let words = draft.isCombo ? comboPrice(draft) : shortWhat(draft, quote: notice.quote)
            let order = t(draft.side == .buy ? "ticket.short.buy" : "ticket.short.sell", count, name, words)
            return localizer.slotted("notifications.text.rejectedFor", ["sym": order])
        case .notArrived: key = "notArrived"
        case .answerLost: key = "answerLost"
        case .unconfirmed: key = "unconfirmed"
        case .notWrittenDown: key = "notWrittenDown"
        case .placed: key = "placed"
        case .changed: key = "changed"
        case .cancelled: key = "cancelled"
        case .expired: key = "expired"
        case .changeRefused: key = "notChanged"
        case .cancelRefused: key = "notCancelled"
        case .message: key = "message"
        case .partsDiffer: key = "partsDiffer"
        case .stopGone: key = "stopGone"
        case .endedUnseen: key = "endedUnseen"
        // What counts is the position, not the order that is gone.
        case .leftWithoutStop: return t("notifications.fact.sample.leftWithoutStop", contractLabel(draft.contract))
        case .stopsCoverPart:
            return t(
                "notifications.fact.sample.stopsCoverPart",
                contractLabel(draft.contract),
                KeelFormat.quantity(notice.stopsCover ?? 0),
                KeelFormat.quantity(notice.positionSize ?? notice.quantity)
            )
        }
        return t("notifications.fact.sample.\(key)", titleWithSize(of: draft, quantity: notice.quantity, quote: notice.quote))
    }

    /// `"Buy limit 184.00 \u{00D7} 100 NVDA"`. The title of a combination names the underlying already.
    func titleWithSize(of draft: OrderDraft, quantity: Decimal, quote: Quote? = nil) -> String {
        let label = draft.isCombo ? "" : " \(contractLabel(draft.contract))"
        return "\(title(of: draft, quote: quote)) \u{00D7} \(KeelFormat.quantity(quantity))\(label)"
    }

    /// The order as a sentence and what followed; what IBKR said stays in IBKR's words.
    public func body(of notice: OrderNotice, at moment: Date) -> String {
        let draft = notice.draft
        var parts: [String] = []
        if notice.tellsOrder {
            let whole = sentence(
                for: draft, quantity: notice.quantity, quote: notice.quote, schedule: draft.contract.sessionSchedule(), now: moment
            )
            parts.append(t("notifications.order.sentence", whole))
        }
        if let said = notice.brokerWords {
            parts.append(t("notifications.order.ibkrSaid", reason(notice.detail.isEmpty ? said : Self.withStop(said))))
        }
        if let filled = notice.filled, let part = OrderTally(total: notice.quantity, filled: filled).hadFilled(localizer) { parts.append(part) }
        if !notice.detail.isEmpty {
            // Why an order ended is one of Keel's sentences or IBKR's words, and so is what an older notice has behind "IBKR: ".
            let isReason = [.cancelled, .expired].contains(notice.news) || notice.detail.hasPrefix("IBKR: ")
            var words = isReason ? reason(notice.detail) : line(notice.detail)
            if !isReason, words == notice.detail, words.hasSuffix(".") {
                // Why an order ended stands without a full stop in its row, and is known that way.
                let known = line(String(words.dropLast()))
                if known != String(words.dropLast()) { words = t("notifications.order.sentence", known) }
            }
            parts.append(words)
        }
        if let entry = notice.entry {
            let isStop = draft.menuEntryId != .limit
            parts.append(t(
                isStop ? "notifications.order.withoutStop" : "notifications.order.withoutTarget", titleWithSize(of: entry, quantity: Decimal(entry.quantity))
            ))
        }
        if let stops = notice.stopsGone, !stops.isEmpty {
            let names = localizer.list(stops.map { "\(title(of: $0)) \u{00D7} \(KeelFormat.quantity(Decimal($0.quantity)))" })
            parts.append(t(notice.news == .stopGone ? "became.stopWentWithEntry" : "review.sent.stillNoStop", names))
        }
        if !notice.cancelledBefore.isEmpty {
            let names = notice.cancelledBefore.map { titleWithSize(of: $0, quantity: Decimal($0.quantity)) }
            parts.append(t("review.fact.cancelledBefore", localizer.sentenceList(names)))
        }
        return together(parts, isFullWidth: localizer.language == .simplifiedChinese)
    }

    /// Sentences one after the other. A Chinese full stop brings its own room; the one of an English sentence, such as IBKR's, needs a space.
    func together(_ sentences: [String], isFullWidth: Bool) -> String {
        sentences.reduce(into: "") { text, next in
            if let end = text.last, !isFullWidth || end.isASCII { text += " " }
            text += next
        }
    }

    /// IBKR's words before a sentence of Keel's.
    static func withStop(_ words: String) -> String {
        words.last.map { ".!?".contains($0) } == true ? words : words + "."
    }

    /// A working order on the line of a chart: `"Buy stop limit, limit 221.00 \u{00D7} 100"` (`ORDER-WINDOW-TYPES.md` §5), with the words
    /// of the order window. `price` is where the line stands. Every chart takes them from here.
    public func chartLabel(of order: Order, price: String, quantity: Decimal, quote: Quote? = nil) -> String {
        let type = order.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let size = KeelFormat.quantity(quantity)
        let isBuying = order.side == .buy
        if !isEnglish {
            switch type {
            case "STP": return t(isBuying ? "trade.chartBuyStopQty" : "trade.chartSellStopQty", price, size)
            case "LMT" where order.tif != .opg: return t(isBuying ? "trade.chartBuyLimitQty" : "trade.chartSellLimitQty", price, size)
            default: return "\(title(of: OrderTicketViewModel.draft(for: order), quote: quote)) \u{00D7} \(size)"
            }
        }
        let words: String
        switch type {
        case "TRAIL", "TRAIL LIMIT": words = "trailing stop"
        case "TRAIL MIT": words = "trailing trigger"
        case "MIT": words = "if touched"
        case "LIT": words = "limit if touched, limit"
        case "STP LMT": words = "stop limit, limit"
        default: words = PeekPositionKinds.orderTypeWord(order)
        }
        return "\(isBuying ? "Buy" : "Sell") \(words) \(price) \u{00D7} \(size)"
    }

    /// The whole order as one sentence: what is bought or sold, at which price, for how long, in which hours, and on
    /// which conditions (`ORDER-WINDOW-TYPES.md` §4.1).
    public func sentence(
        for draft: OrderDraft,
        quantity: Decimal,
        quote: Quote? = nil,
        rule: PriceIncrementRule? = nil,
        schedule: SessionSchedule,
        now: Date,
        wording: OrderWordingChoice = .long,
        waitsForItsHours: Bool = true
    ) -> String {
        guard wording == .long else { return shortSentence(for: draft, quantity: quantity) }
        let isBuying = draft.side == .buy
        let hours = hoursClause(
            draft.isCombo ? .regular : draft.fillingHours, tif: draft.tif, schedule: schedule, now: now, waits: waitsForItsHours
        )
        guard !draft.isCombo else {
            // Only a day order ends where the hours end; every other time in force is named.
            let lifetime = draft.tif == .day ? [] : [timeInForce(draft)]
            return joined([title(of: draft), legCount(draft.comboLegs.count), comboPrice(draft)] + lifetime + [hours])
        }
        let head: String
        if draft.isOption {
            let name = contractName(draft.contract, isPlural: quantity != 1)
            head = t(isBuying ? "ticket.sentence.buyContracts" : "ticket.sentence.sellContracts", KeelFormat.quantity(quantity), name)
        } else {
            head = t(
                isBuying ? "ticket.sentence.buyShares" : "ticket.sentence.sellShares",
                KeelFormat.quantity(quantity),
                draft.contract.symbol
            )
        }
        var parts = [head, what(draft, quote: quote, rule: rule)]
        if let auction = draft.menuEntryId.flatMap({ OrderDescriber.auctionTiming(for: $0, now: now, schedule: schedule) }) {
            if localizer.clock.isDefault {
                switch (auction.kind, auction.isToday) {
                case (.opening, _): parts.append(t("ticket.sentence.openingAuction", auction.timeLabel, day(auction.tradeDate)))
                case (.closing, true): parts.append(t("ticket.sentence.closingAuctionToday", auction.timeLabel))
                case (.closing, false): parts.append(t("ticket.sentence.closingAuction", auction.timeLabel, day(auction.tradeDate)))
                }
            } else {
                parts.append(convertedAuctionClause(auction, now: now))
            }
        } else {
            parts += [timeInForce(draft), hours]
        }
        return joined(parts + extras(of: draft))
    }

    /// `"Dec 21, 9:30 PM"` with the day in the language of the person; a time alone stays as it is.
    func timeWithDay(_ time: String) -> String {
        guard let (_, _, clock) = TypedTime.dated(time) else { return time }
        return "\(WorkspaceDayNames(language: localizer.language).translated(String(time.dropLast(clock.count + 2)))), \(clock)"
    }

    /// What was set beside price and time: the start, the shown part, IBKR's algorithm, the conditions.
    private func extras(of draft: OrderDraft) -> [String] {
        var parts: [String] = []
        if let time = draft.goodAfterTime, !time.isEmpty {
            if localizer.clock.isDefault {
                parts.append(t("ticket.sentence.goodAfter", timeWithDay(time)))
            } else {
                parts.append(t("time.ticket.sentence.goodAfter", convertedGoodAfter(time)))
            }
        }
        if let shown = draft.displaySize, shown > 0 { parts.append(t("ticket.sentence.showsOnly", KeelFormat.integer(shown))) }
        if let move = draft.adjustableStop?.complete {
            let key = Self.adjustmentKey(draft.menuEntryId, "ticket.sentence.stopMoves")
            parts.append(t(key, price(move.stop, in: draft), price(move.trigger, in: draft)))
        }
        if let algorithm = draft.algoStrategy, !algorithm.isEmpty {
            parts.append(algorithm == "Adaptive"
                ? t("ticket.sentence.adaptive", t("ticket.priority.\((draft.adaptivePriority ?? .normal).rawValue)"))
                : algorithm)
        }
        let (conditions, isCancel) = draft.allConditions
        if let first = conditions.first {
            let words = zip(conditions, conditions.dropFirst()).reduce(condition(first, isCancel: isCancel)) { text, pair in
                t(pair.0.conjunctionIsAnd ? "ticket.condition.and" : "ticket.condition.or", text, condition(pair.1, isCancel: isCancel))
            }
            parts.append(t(isCancel ? "ticket.sentence.cancelIf" : "ticket.sentence.onlyIf", words))
        }
        return parts
    }

    /// The one-time move makes a plain stop of every kind of stop: the words say what is lost with it.
    static func adjustmentKey(_ type: OrderMenuEntryId?, _ key: String) -> String {
        switch type {
        case .stopLimit: key + ".limit"
        case .trailingStop, .trailingStopLimit: key + ".trail"
        default: key
        }
    }

    /// `"100 AAPL \u{00B7} GTC"`: size and time of an order below its title, as `OrderDescription.detail` has it in English.
    public func detail(of order: Order) -> String {
        let draft = OrderTicketViewModel.draft(for: order)
        let separator = " \u{00B7} "
        guard !draft.isCombo else { return [legCount(draft.comboLegs.count), comboPrice(draft)].joined(separator: separator) }
        var time = draft.tif.rawValue
        if draft.tif == .gtd, let date = draft.goodTillDate, !date.isEmpty { time += " \(dayText(date))" }
        let hours = draft.fillingHours == .regular ? [] : [t("ticket.sentence.hours.\(draft.fillingHours.rawValue)")]
        return (["\(KeelFormat.quantity(order.totalQuantity)) \(contractLabel(draft.contract))", time] + hours + extras(of: draft))
            .joined(separator: separator)
    }

    /// A working order behind its side, on a tile that already names the symbol: `"600, stop 172.00"` (A71).
    public func tileDetail(of order: Order, quote: Quote?) -> String {
        let draft = OrderTicketViewModel.draft(for: order)
        guard !draft.isCombo else { return detail(of: order) }
        let contract = draft.isOption ? String(contractLabel(draft.contract).dropFirst(draft.contract.symbol.count)) : ""
        return joined([KeelFormat.quantity(order.totalQuantity) + contract, what(draft, quote: quote)])
    }

    /// A working order as one sentence.
    public func sentence(
        for order: Order,
        quote: Quote? = nil,
        schedule: SessionSchedule,
        now: Date,
        wording: OrderWordingChoice = .long
    ) -> String {
        sentence(
            for: OrderTicketViewModel.draft(for: order),
            quantity: order.totalQuantity,
            quote: quote,
            schedule: schedule,
            now: now,
            wording: wording,
            waitsForItsHours: OrderDescriber.waitsForItsHours(order.status)
        )
    }

    /// Behind the tag of an order on a chart: `" · EXT"`, or `" · 24/7"`; empty for an order in regular hours.
    public func hoursSuffix(of order: Order) -> String {
        let hours = order.effectiveTradingHoursChoice
        if hours.reachesEarlyVenue { return " \u{00B7} \(hours.badgeMark)" }
        return order.outsideRth && hours.filling(order.orderType) == hours ? t("trade.extSuffix") : ""
    }

    /// `"Good till Dec 30, 4:00 PM ET"`, or the name of another time in force; in English, as the domain writes it (`REH-O7`).
    static func timeInForceLabel(of order: Order, schedule: SessionSchedule, now: Date) -> String {
        let phrases = TradingPhrases(localizer: .english, now: now)
        guard order.tif == .gtd, let raw = order.goodTillDate, let day = phrases.parsedDay(raw) else { return order.tif.label }
        let end = order.fillingHours.closingMinute(on: day, schedule: schedule)
        return "Good till \(phrases.shortDay(day)), \(KeelFormat.timeOfDay(minute: end)) ET"
    }

    /// The same in the user's language.
    func timeInForceText(of order: Order, schedule: SessionSchedule) -> String {
        guard order.tif == .gtd, let raw = order.goodTillDate, let day = parsedDay(raw) else { return text(order.tif.label) }
        let end = order.fillingHours.closingMinute(on: day, schedule: schedule)
        if localizer.clock.isDefault {
            return t("ticket.tif.goodTill", shortDay(day), KeelFormat.timeOfDay(minute: end))
        }
        let endInstant = day.easternDate(minuteOfDay: end)
        let localWall = localizer.clock.wallTime(of: endInstant)
        return t("time.ticket.tif.goodTill", shortDay(localWall.date), localizer.formattedTimeWithZone(of: endInstant))
    }

    /// `["LIT", "101.15", "LMT", "112.45"]`: the type of an order with its prices, in IBKR's own abbreviations.
    func priceCodes(of draft: OrderDraft) -> [String] {
        let isBuying = draft.side == .buy
        func number(_ value: Double?) -> String { value.map { price(abs($0), in: draft) } ?? "" }
        func amount(_ distance: TrailingDistance?) -> String { self.distance(distance).replacingOccurrences(of: " %", with: "%") }
        var codes: [String]
        if draft.isCombo {
            let isCredit = (draft.side == .sell) != ((draft.limitPrice ?? 0) < 0)
            codes = [draft.orderType == "MKT" ? "MKT" : "LMT \(draft.limitPrice.map { self.offset(abs($0)) } ?? "") \(isCredit ? "CREDIT" : "DEBIT")"]
        } else if let type = draft.menuEntryId {
            codes = [type.entry.chip]
            switch type {
            case .market, .marketToLimit, .marketOnOpen, .marketOnClose: break
            case .limit, .limitOnOpen, .limitOnClose: codes.append(number(draft.limitPrice))
            case .midPrice: break
            case .stop: codes.append(number(draft.stopPrice))
            case .stopLimit: codes += [number(draft.stopPrice), "LMT", number(draft.limitPrice)]
            case .trailingStop, .trailingMarketIfTouched: codes.append(amount(draft.trailing))
            case .trailingStopLimit: codes += [amount(draft.trailing), "OFFSET", draft.limitOffset.map { self.offset(abs($0)) } ?? ""]
            case .marketIfTouched: codes.append(number(draft.triggerPrice))
            case .limitIfTouched: codes += [number(draft.triggerPrice), "LMT", number(draft.limitPrice)]
            case .relative, .snapToMidpoint, .snapToMarket:
                let offset = abs(draft.offsetValue ?? 0)
                let sign = (type == .relative) == isBuying ? "+" : KeelFormat.minusSign
                if offset > 1e-9 { codes.append(sign + amount(TrailingDistance(mode: draft.offsetMode, value: offset))) }
            }
            if type.entry.group == .trailing, let start = draft.initialStop { codes += ["START", number(start)] }
            if type.entry.fields.contains(.priceCap), let cap = draft.priceCap, cap > 0 { codes += ["CAP", number(cap)] }
        } else {
            codes = [draft.orderType, number(draft.limitPrice ?? draft.stopPrice)]
        }
        return codes.filter { !$0.isEmpty }
    }

    /// The order as traders write it: `"Buy 100 NVDA LMT 184.30 DAY"`. The type, the time in force and the hours stand in IBKR's own
    /// abbreviations, the same in both languages, and whatever was set is there.
    private func shortSentence(for draft: OrderDraft, quantity: Decimal) -> String {
        let isBuying = draft.side == .buy
        func number(_ value: Double?) -> String { value.map { price(abs($0), in: draft) } ?? "" }
        var codes = priceCodes(of: draft)
        // An order for an auction says so by its type.
        if !["MOO", "LOO", "MOC", "LOC"].contains(codes.first ?? "") {
            codes.append(draft.tif.rawValue)
            if draft.tif == .gtd, let date = draft.goodTillDate, !date.isEmpty { codes.append(dayText(date)) }
        }
        if !draft.isCombo {
            switch draft.fillingHours {
            case .regular: break
            case .extended: codes.append(hoursMark("EXT"))
            case .always, .earlyVenueOnly: codes.append(draft.tradingHours.badgeMark)
            }
        }
        if let time = draft.goodAfterTime, !time.isEmpty {
            let shown = localizer.clock.isDefault ? time : convertedGoodAfter(time)
            codes += ["GAT", shown]
        }
        if let shown = draft.displaySize, shown > 0 { codes += ["DISPLAY", KeelFormat.integer(shown)] }
        if let move = draft.adjustableStop?.complete { codes += ["ADJ STP", number(move.stop), "AT", number(move.trigger)] }
        if let algorithm = draft.algoStrategy, !algorithm.isEmpty {
            codes.append(algorithm == "Adaptive" ? "ADAPTIVE \((draft.adaptivePriority ?? .normal).rawValue.uppercased())" : algorithm)
        }
        let (conditions, isCancel) = draft.allConditions
        if !conditions.isEmpty {
            codes.append(isCancel ? "CANCEL IF" : "IF")
            codes.append(conditions.enumerated().map { index, condition in
                (index == 0 ? "" : conditions[index - 1].conjunctionIsAnd ? "AND " : "OR ")
                    + conditionCode(condition, price: number(condition.threshold))
            }.joined(separator: " "))
        }
        let name = draft.isCombo
            ? "\(draft.contract.symbol) \(comboName(draft.comboName))"
            : draft.isOption ? contractLabel(draft.contract) : draft.contract.symbol
        return t(
            isBuying ? "ticket.short.buy" : "ticket.short.sell",
            KeelFormat.quantity(quantity), name, codes.filter { !$0.isEmpty }.joined(separator: " ")
        )
    }

    /// `"SPY > 615.00"`, `"SPY VOLUME > 1,000,000"`, `"TIME > 10:00 AM Dec 22"`.
    private func conditionCode(_ condition: OrderConditionSpec, price: String) -> String {
        let sign = condition.operator == .above ? ">" : "<"
        let name = condition.symbol ?? "?"
        switch condition.kind {
        case .price: return "\(name) \(sign) \(price)"
        case .percent: return "\(name) CHANGE \(sign) \(condition.valueLabel)"
        case .volume: return "\(name) VOLUME \(sign) \(condition.valueLabel)"
        case .margin: return "MARGIN CUSHION \(sign) \(condition.valueLabel)"
        case .time:
            let time = condition.watchedTime
            if localizer.clock.isDefault {
                return (["TIME", sign, time.map { KeelFormat.timeOfDay(minute: $0.minute) } ?? KeelFormat.emDash] + [time?.day.map(shortDay)].compactMap(\.self))
                    .joined(separator: " ")
            }
            guard let time else { return "TIME \(sign) \(KeelFormat.emDash)" }
            let instant = (time.day ?? today).easternDate(minuteOfDay: time.minute)
            let local = localizer.clock.wallTime(of: instant)
            let localNowDate = localizer.clock.wallTime(of: effectiveNow).date
            let shownTime = localizer.clock.time(minute: local.minuteOfDay)
            if time.day != nil {
                return ["TIME", sign, shownTime, shortDay(local.date)].joined(separator: " ")
            }
            let dayPart = local.date != localNowDate ? localizer.shortWeekday(local.date.weekday) : nil
            return (["TIME", sign] + [dayPart, shownTime].compactMap(\.self)).joined(separator: " ")
        }
    }

    /// `"day order"`, `"good till cancelled"`, `"good till Dec 18"`.
    private func timeInForce(_ draft: OrderDraft) -> String {
        if draft.tif == .gtd, let date = draft.goodTillDate, !date.isEmpty { return t("ticket.tif.words.untilDate", dayText(date)) }
        return t("ticket.tif.words.\(draft.tif.rawValue)")
    }

    public func joined(_ clauses: [String]) -> String {
        clauses.joined(separator: t("ticket.sentence.separator"))
    }

    public func legCount(_ count: Int) -> String {
        count == 1 ? t("ticket.combo.oneLeg") : t("ticket.combo.legs", String(count))
    }

    /// `"net debit 2.35"`, or `market`.
    public func comboPrice(_ draft: OrderDraft) -> String {
        guard draft.orderType != "MKT" else { return t("ticket.what.market") }
        let isCredit = (draft.side == .sell) != ((draft.limitPrice ?? 0) < 0)
        return t(isCredit ? "ticket.combo.netCredit" : "ticket.combo.netDebit", offset(abs(draft.limitPrice ?? 0)))
    }

    /// `"SPY is above 615.00"`, or `"SPY rises above 615.00"` for a cancel condition.
    public func condition(_ condition: OrderConditionSpec, isCancel: Bool) -> String {
        let isAbove = condition.operator == .above
        let name = condition.symbol ?? t("ticket.condition.anotherSymbol")
        if condition.kind == .time {
            let time = condition.watchedTime.map { time -> String in
                if localizer.clock.isDefault {
                    let clock = KeelFormat.timeOfDay(minute: time.minute)
                    return time.day.map { t("ticket.condition.timeOnDay", clock, shortDay($0)) } ?? t("ticket.condition.timeOfDay", clock)
                }
                let instant = (time.day ?? today).easternDate(minuteOfDay: time.minute)
                let local = localizer.clock.wallTime(of: instant)
                if time.day != nil {
                    return t("time.ticket.condition.timeOnDay", localizer.formattedTimeWithZone(of: instant), shortDay(local.date))
                }
                let localNowDate = localizer.clock.wallTime(of: effectiveNow).date
                return localizer.formattedTimeWithZone(of: instant, relativeTo: localNowDate)
            }
            return t(isAbove ? "ticket.condition.timeAfter" : "ticket.condition.timeBefore", time ?? KeelFormat.emDash)
        }
        let isPrice = condition.kind == .price
        let key = isCancel && isPrice ? (isAbove ? "risesAbove" : "fallsBelow") : (isAbove ? "isAbove" : "isBelow")
        return t("ticket.condition.\(key)", isPrice ? name : t("ticket.condition.what.\(condition.kind.rawValue)", name), condition.valueLabel)
    }

    /// `"regular hours (until 4:00 PM ET)"`, or its hours of every day: `"extended hours (9:00 PM to 8:00 PM ET)"`. The times come from the
    /// domain's rule for the time in force.
    func hoursClause(
        _ choice: TradingHoursChoice, tif: TimeInForce, schedule: SessionSchedule, now: Date, waits: Bool = true
    ) -> String {
        if !localizer.clock.isDefault {
            return convertedHoursClause(choice, tif: tif, schedule: schedule, now: now, waits: waits)
        }
        let clause = waits
            ? HoursSentences.reviewHoursClause(choice: choice, tif: tif, workingFrom: now, schedule: schedule)
            : HoursSentences.reviewHoursClause(choice: choice, tif: tif, tradeDate: schedule.tradeDate(at: now), schedule: schedule)
        let words = t("ticket.sentence.hours.\(choice.rawValue)")
        if let span = clause.firstMatch(of: #/\(([a-zA-Z]+day|tomorrow) (.+) to (.+) ET\)/#) {
            return t("ticket.sentence.spanOn", words, relativeDay(String(span.1)), String(span.2), String(span.3))
        }
        if let until = clause.firstMatch(of: #/\(until (.+ ET tomorrow|[A-Z][a-z]+day .+ ET)\)/#), let moment = clock(String(until.1)) {
            return t("ticket.sentence.untilMoment", words, moment)
        }
        if let span = clause.firstMatch(of: #/\((.+) to (.+) ET\)/#) {
            let isEvening = choice.covers(.overnight) && schedule.profile == .usEquities
            return t(isEvening ? "ticket.sentence.spanEvening" : "ticket.sentence.span", words, String(span.1), String(span.2))
        }
        guard let until = clause.firstMatch(of: #/\(until (.+) ET\)/#) else { return words }
        return t("ticket.sentence.until", words, String(until.1))
    }

    /// `tomorrow` and `Monday` in the words of the language.
    private func relativeDay(_ english: String) -> String {
        english == "tomorrow" ? t("ticket.sentence.tomorrow") : weekdayName(english)
    }

    /// `tomorrow` or `Monday` when `day` is not today.
    func nameOfOtherDay(_ day: TradeDate, seenFrom now: Date) -> String? {
        switch RelativeDay(day, seenFrom: now) {
        case .today: nil
        case .tomorrow: relativeDay("tomorrow")
        case .weekday(let name): relativeDay(name)
        }
    }

    /// The text of `key`, or its form for a session of tomorrow or of a later day.
    func onItsDay(_ key: String, _ day: TradeDate, seenFrom now: Date) -> String {
        switch RelativeDay(day, seenFrom: now) {
        case .today: t(key)
        case .tomorrow: t(key + ".tomorrow")
        case .weekday(let name): t(key + ".weekday", weekdayName(name))
        }
    }

    /// What the order does, without its size and time.
    func what(_ draft: OrderDraft, quote: Quote?, rule: PriceIncrementRule? = nil) -> String {
        let isBuying = draft.side == .buy
        let levels = TicketCalculator.levels(for: draft, quote: quote, rule: rule)
        // A price that is still missing is left out; 0.00 would be a price nobody typed.
        func key(_ name: String, _ values: Double?...) -> String {
            localizer.format("ticket.what.\(name)", arguments: values.map { $0.map { price($0, in: draft) } ?? "" })
                .trimmingCharacters(in: .whitespaces)
        }
        func then(_ limit: Double?) -> [String] {
            limit.map { [key("thenLimit", $0)] } ?? []
        }
        guard let type = draft.menuEntryId else {
            let name = draft.orderType.lowercased()
            return (draft.limitPrice ?? draft.stopPrice).map { "\(name) \(price($0, in: draft))" } ?? name
        }
        let cap = draft.priceCap.flatMap { $0 > 0 ? key(isBuying ? "atMost" : "atLeast", $0) : nil }
        let start = levels.start ?? draft.initialStop
        let offset = abs(draft.offsetValue ?? 0)
        switch type {
        case .limit: return key("limit", draft.limitPrice ?? (levels.referencePrice > 0 ? levels.referencePrice : nil))
        case .market: return key("market")
        case .marketToLimit: return key("marketToLimit")
        case .midPrice: return joined([key("midpoint")] + (cap.map { [$0] } ?? []))
        case .stop: return key("stop", draft.stopPrice ?? levels.referencePrice)
        case .stopLimit: return joined([key("stop", draft.stopPrice)] + then(draft.limitPrice))
        case .trailingStop, .trailingStopLimit:
            let trail = start.map { t("ticket.what.trailingStopNow", distance(draft.trailing), price($0, in: draft)) }
                ?? t("ticket.what.trailingStop", distance(draft.trailing))
            return type == .trailingStop ? trail : joined([trail, t("ticket.what.thenLimitPast", draft.limitOffset.map { self.offset(abs($0)) } ?? "").trimmingCharacters(in: .whitespaces)])
        case .trailingMarketIfTouched:
            return start.map { t("ticket.what.trailingTouchedNow", distance(draft.trailing), price($0, in: draft)) }
                ?? t("ticket.what.trailingTouched", distance(draft.trailing))
        case .marketIfTouched: return key("marketIfTouched", draft.triggerPrice)
        case .limitIfTouched: return joined([key("limitIfTouched", draft.triggerPrice)] + then(draft.limitPrice))
        case .marketOnOpen: return key("marketOnOpen")
        case .limitOnOpen: return key("limitOnOpen", draft.limitPrice)
        case .marketOnClose: return key("marketOnClose")
        case .limitOnClose: return key("limitOnClose", draft.limitPrice)
        case .relative:
            let words = t(
                isBuying ? "ticket.what.relativeBid" : "ticket.what.relativeAsk",
                distance(TrailingDistance(mode: draft.offsetMode, value: offset))
            )
            return joined([words] + (cap.map { [$0] } ?? []))
        case .snapToMidpoint:
            guard offset > 1e-9 else { return key("snapMidpoint") }
            return key(isBuying ? "snapMidpointLess" : "snapMidpointPlus", offset)
        case .snapToMarket:
            guard offset > 1e-9 else { return key(isBuying ? "snapAsk" : "snapBid") }
            return key(isBuying ? "snapAskLess" : "snapBidPlus", offset)
        }
    }

    // MARK: - Typed Prices

    /// What a typed price became: `rounded to 184.05`, `bid 184.10`, `+0.50% from bid 184.10`.
    public func priceNote(_ english: String) -> String {
        guard !isEnglish else { return english }
        if let match = english.wholeMatch(of: #/rounded to (\S+)/#) {
            return t("ticket.note.rounded", String(match.1))
        }
        if let match = english.wholeMatch(of: #/(\S+) from (.+)/#) {
            return t("ticket.note.moved", String(match.1), quoted(String(match.2)))
        }
        return quoted(english)
    }

    /// `"bid 184.10"` with the word in the user's language.
    private func quoted(_ english: String) -> String {
        let parts = english.split(separator: " ")
        guard parts.count == 2, let key = Self.book.terms[String(parts[0])] else { return english }
        return "\(localizer.string(key)) \(parts[1])"
    }

    // MARK: - The Domain's Explanations

    /// Fast zero-allocation filter: in English with a non-default clock, any string containing none of these clock/relative markers
    /// cannot contain a time to convert, avoiding cache-key allocation and template scanning on live quote/distance strings.
    private static func mayNeedClockConversion(_ english: String) -> Bool {
        let utf8 = english.utf8
        if utf8.contains(UInt8(ascii: ":")) { return true }
        var prev: UInt8 = 0
        for byte in utf8 {
            if byte == UInt8(ascii: "M"), prev == UInt8(ascii: "A") || prev == UInt8(ascii: "P") { return true }
            if byte == UInt8(ascii: "T"), prev == UInt8(ascii: "E") { return true }
            prev = byte
        }
        return english.contains("today") || english.contains("Today") || english.contains("tomorrow") || english.contains("evening")
    }

    private struct PhraseCacheKey: Hashable, Sendable {
        let language: SupportedLanguage
        let clockId: UInt64
        let todayDay: TradeDate
        let localTodayDay: Int
        let kind: UInt8
        let source: String
    }

    /// Phrases whose resolved date depends on the exact minute of `effectiveNow` (`TypedTime.moment`) skip the day-level cache.
    private static func isMinuteSensitive(_ english: String) -> Bool {
        english.contains("Good after") || english.contains("good after")
            || english.contains("ends before") || english.contains("Waits until")
            || english.contains("starts at")
    }

    private func cachedLookup(kind: UInt8, _ english: String, compute: () -> String) -> String {
        if referenceInstant != nil, !localizer.clock.isDefault, Self.isMinuteSensitive(english) {
            return compute()
        }
        let localDay = localizer.clock.isDefault ? 0 : localizer.clock.localEpochDay(of: effectiveNow)
        let key = PhraseCacheKey(
            language: localizer.language,
            clockId: localizer.clock.identity,
            todayDay: today,
            localTodayDay: localDay,
            kind: kind,
            source: english
        )
        if let cached = Self.phraseCache.withLock({ $0[key] }) { return cached }
        let result = compute()
        Self.phraseCache.withLock { cache in
            if cache.count >= Self.phraseCacheLimit { cache.removeAll(keepingCapacity: true) }
            cache[key] = result
        }
        return result
    }

    /// An explanation of the domain in the user's language. Sentence by sentence: what has no key stays as it is.
    public func text(_ english: String) -> String {
        guard needsConversion, !english.isEmpty else { return english }
        if isEnglish, !Self.mayNeedClockConversion(english) { return english }
        return cachedLookup(kind: 0, english) { translatedText(english) }
    }

    /// The panels ask for the same explanations at every change of a price; each is looked up once without allocating a string key.
    private static let phraseCache = Mutex<[PhraseCacheKey: String]>([:])
    private static let phraseCacheLimit = 6_000

    private func translatedText(_ english: String) -> String {
        // A sentence that is bound against line breaks has spaces of another kind; the catalog has plain ones.
        if english.contains("\u{00A0}") {
            let plain = english.replacing("\u{00A0}", with: " ")
            let shown = translatedText(plain)
            guard shown != plain else { return english }
            return shown.replacing(#/(\d) (AM|PM)/#) { "\($0.1)\u{00A0}\($0.2)" }
        }
        if let whole = waiting(english) ?? translation(of: english) { return whole }
        let sentences = Self.sentences(of: english)
        guard sentences.count > 1 else { return english }
        let isFullWidth = localizer.language == .simplifiedChinese
        return together(sentences.map { translation(of: $0) ?? $0 }, isFullWidth: isFullWidth)
    }

    /// What a working order waits for, `"Waits for the entry to fill; Waits for its start time."`: each cause has its key, without the full stop.
    private func waiting(_ english: String) -> String? {
        // "Waits until 11:00 AM ET, then every trading day from ..." is one sentence with a key of its own.
        guard english.hasSuffix("."), !english.contains(" ET, then "), ["Waits ", "Shares to borrow ", "Sending to IBKR", "Held at IBKR"].contains(where: english.hasPrefix) else { return nil }
        let causes = english.dropLast().components(separatedBy: "; ")
        let shown = causes.compactMap { translation(of: $0) }
        return shown.count == causes.count ? t("notifications.order.sentence", localizer.sentenceList(shown)) : nil
    }

    /// Why an order was refused or ended. A sentence of Keel's own is known as a whole; anything else is IBKR's and stays letter for letter:
    /// no text with gaps is tried on it.
    public func reason(_ english: String) -> String {
        let english = english == CompletedOrder.endedUnseenText ? "Cancelled" : english
        guard needsConversion, !english.isEmpty else { return english }
        if isEnglish, !Self.mayNeedClockConversion(english) { return english }
        return cachedLookup(kind: 3, english) {
            if let key = Self.book.exact[english] {
                if !localizer.clock.isDefault, let custom = convertedExact(key: key) { return custom }
                return localizer.string(key)
            }
            guard english.hasSuffix("."), let key = Self.book.exact[String(english.dropLast())] else { return english }
            let body = (!localizer.clock.isDefault ? convertedExact(key: key) : nil) ?? localizer.string(key)
            return t("notifications.order.sentence", body)
        }
    }

    /// A line that joins short parts with middle dots, each part explained on its own: `"9:35 AM · Rejected"`.
    public func line(_ english: String) -> String {
        guard needsConversion, english.contains(where: \.isLetter) else { return english }
        if isEnglish, !Self.mayNeedClockConversion(english) { return english }
        return cachedLookup(kind: 1, english) {
            let separator = " \u{00B7} "
            let parts = english.components(separatedBy: separator)
            let shown = parts.map { part in
                // The sentence of an order is a list of clauses and ends with its hours; the full stop belongs to none of them.
                // "Waits for the closing auction (4:00 PM ET)." is a sentence of its own.
                let isOrder = part.hasSuffix(" ET).") && !part.hasPrefix("Waits for ")
                let clauses = isOrder ? String(part.dropLast()) : part
                let explained = text(clauses)
                let shown = explained == clauses ? term(clauses) : explained
                guard isOrder else { return shown }
                return shown == clauses ? part : shown + (localizer.language == .simplifiedChinese ? "\u{3002}" : ".")
            }
            return parts.count > 1 && shown == parts ? text(english) : shown.joined(separator: separator)
        }
    }

    /// Writes the day and right of every contract in `text` in the user's language: `"TSLA Dec 18 340 P"`, `"NVDA Jan 15 192.5 Call"`.
    public func withDays(ofContractsIn text: String) -> String {
        guard !isEnglish else { return text }
        return text.replacing(#/([A-Z][A-Z0-9.]*) ([A-Z][a-z]{2} \d{1,2}) ([\d.]+) (Calls?|Puts?|[CP])\b/#) { match in
            t("ticket.contract.\(match.4.hasPrefix("C") ? "call" : "put")", String(match.1), dayText(String(match.2)), String(match.3))
        }
    }

    /// A single word or name of the domain, such as a market holiday.
    public func term(_ english: String) -> String {
        guard needsConversion, !english.isEmpty else { return english }
        if isEnglish, !Self.mayNeedClockConversion(english) { return english }
        return cachedLookup(kind: 2, english) { word(english, depth: 0) }
    }

    /// The sentences of `english` that no key covers. Tests use it to keep the catalog complete.
    func untranslated(in english: String) -> [String] {
        let reader = isEnglish ? TradingPhrases(localizer: Localizer(language: .simplifiedChinese), today: today) : self
        guard !english.isEmpty, reader.translation(of: english) == nil else { return [] }
        return Self.sentences(of: english).filter { reader.translation(of: $0) == nil }
    }

    private func translation(of english: String, depth: Int = 0) -> String? {
        if let key = Self.book.exact[english] {
            if !localizer.clock.isDefault, let custom = convertedExact(key: key) { return custom }
            return localizer.string(key)
        }
        guard depth < 5 else { return nil }
        for template in Self.book.templates {
            guard let captures = template.captures(in: english) else { continue }
            // `Moved Days to expiry.`: the name of a column is one value, not a name and a place (A111).
            if captures.count == 2, Self.book.exact["\(captures[0]) to \(captures[1])"] != nil { continue }
            // Inside a value a list is read item by item: `"Dec 3, trading day"` is no number of days.
            if depth > 0, template.pieces[0].isEmpty, captures[0].contains(", ") { continue }
            if !localizer.clock.isDefault, let custom = convertedTemplate(key: template.key, captures: captures, depth: depth) {
                return custom
            }
            let quoted = Self.gapsOfIBKR[template.key]
            let values = captures.enumerated().map { place, value in
                place == quoted ? reason(String(value)) : word(String(value), depth: depth + 1)
            }
            // A short template around words nobody translated is an accident: IB's own sentences stay as IB wrote them.
            if !isEnglish, template.literalLength < 12, zip(captures, values).contains(where: { $0 == $1 && Self.isProse($0) }) { continue }
            // `Sell stop 172.00` names an order, `Sell NVDA` a stock: in Chinese the first is one word, without a space.
            let isOrderType = values.first?.first.map { $0.isLetter && !$0.isASCII } == true
            if isOrderType, template.pieces == ["Buy ", ""] { return t("ticket.title.buyType", values[0]) }
            if isOrderType, template.pieces == ["Sell ", ""] { return t("ticket.title.sellType", values[0]) }
            return localizer.format(template.key, arguments: values)
        }
        return nil
    }

    /// A value inside an explanation: a figure stays, a word, a day, a time or an order type is written anew.
    func word(_ english: String, depth: Int) -> String {
        guard english.contains(where: \.isLowercase) || english.contains("ET")
            || (!localizer.clock.isDefault && (english.contains("AM") || english.contains("PM"))) else { return english }
        if english.wholeMatch(of: #/\u{201C}[^\u{201D}]*\u{201D}/#) != nil { return english }
        if let key = Self.book.terms[english] { return localizer.string(key) }
        if let type = Self.book.types[english] { return typeLabel(type) }
        if let choice = TradingHoursChoice.allCases.first(where: { $0.label == english }) { return hoursLabel(choice) }
        if let range = WorkspaceDayNames(language: localizer.language).translatedChartRange(english) { return range }
        if parsedDay(english) != nil { return dayText(english) }
        if english.wholeMatch(of: #/[A-Z][a-z]+day/#) != nil { return weekdayName(english) }
        if !localizer.clock.isDefault, let converted = convertedClockWord(english) { return converted }
        let named = edge(english)
        if named != english { return named }
        if let match = english.wholeMatch(of: #/([A-Z][a-z]{2} \d{1,2}:\d{2} [AP]M) to ([A-Z][a-z]{2} \d{1,2}:\d{2} [AP]M)/#) {
            return t("peek.time.span", edge(String(match.1)), edge(String(match.2)))
        }
        if let clock = clock(english) { return clock }
        if let match = english.wholeMatch(of: #/([A-Z][a-z]+day) (\d{1,2}:\d{2} [AP]M)/#) {
            return "\(weekdayName(String(match.1))) \(match.2)"
        }
        // The moment of an order or of a notice of another day: "Dec 18 9:31 AM".
        if let match = english.wholeMatch(of: #/([A-Z][a-z]{2} \d{1,2}) (\d{1,2}:\d{2} [AP]M)/#), parsedDay(String(match.1)) != nil {
            return "\(dayText(String(match.1))) \(match.2)"
        }
        // The state of an auction order names its day in brackets: "(Monday 9:30 AM ET)".
        if localizer.language == .simplifiedChinese, let match = english.wholeMatch(of: #/\((.+)\)/#), let clock = clock(String(match.1)) {
            return "\u{FF08}\(clock)\u{FF09}"
        }
        if let match = english.wholeMatch(of: #/(\d{1,2}:\d{2} [AP]M) to (\d{1,2}:\d{2} [AP]M)/#) {
            return t("peek.time.span", String(match.1), String(match.2))
        }
        if let match = english.wholeMatch(of: #/(?:([A-Z][A-Z0-9. ]*) )?([A-Z][a-z]{2} \d{1,2}) ([\d.]+) (Call|Put|C|P)s?/#) {
            let day = dayText(String(match.2))
            let isCall = match.4.hasPrefix("C")
            let symbol = String(match.1 ?? "")
            return t(isCall ? "ticket.contract.call" : "ticket.contract.put", symbol, day, String(match.3))
                .trimmingCharacters(in: .whitespaces)
        }
        // `3 NVDA Jan 15 192.5 C`: how many, and the contract. What else stands beside a contract is read by its template.
        if english.wholeMatch(of: #/[\d.,]+ [A-Z][A-Z0-9.]* [A-Z][a-z]{2} \d{1,2} [\d.]+ (?:Calls?|Puts?|[CP])/#) != nil {
            return withDays(ofContractsIn: english)
        }
        if let whole = translation(of: english, depth: depth) { return whole }
        let list = english.components(separatedBy: ", ")
        return list.count > 1 ? joined(list.map { word($0, depth: depth) }) : english
    }

    /// `"3:45\u{2013}4:00 PM ET"` (the span of a candle), `"at 9:30 AM ET tomorrow"`, `"Monday 9:30 AM ET"`, `"Mon 4:00 AM ET"`, `"Dec 18 9:31 AM ET"`, `"1:40:00 PM ET"`.
    func clock(_ english: String) -> String? {
        guard let match = english.wholeMatch(of: #/(at )?([A-Z][a-z]+day |[A-Z][a-z]{2} (?:\d{1,2} )?)?((?:\d{1,2}:\d{2}(?: [AP]M)?\u{2013})?\d{1,2}:\d{2}(?::\d{2})? [AP]M) ET( tomorrow)?/#) else {
            return nil
        }
        if !localizer.clock.isDefault {
            return convertedClockExpression(
                hasAt: match.1 != nil,
                dayPrefix: match.2.map { String($0).trimmingCharacters(in: .whitespaces) },
                timeToken: String(match.3),
                isTomorrow: match.4 != nil
            )
        }
        let time = String(match.3)
        let moment: String
        if let weekday = match.2 {
            let day = weekday.trimmingCharacters(in: .whitespaces)
            let named = day.count == 3 ? shortWeekdayName(day) : parsedDay(day) == nil ? weekdayName(day) : dayText(day)
            guard isEnglish || named != day else { return nil }
            moment = t("ticket.when.weekday", named, time)
        } else {
            moment = t(match.4 == nil ? "ticket.when.time" : "ticket.when.tomorrow", time)
        }
        return match.1 == nil ? moment : t("ticket.when.at", moment)
    }

    /// Splits at a full stop that is followed by a new sentence.
    static func sentences(of text: String) -> [String] {
        var result: [String] = []
        var start = text.startIndex
        for boundary in text.matches(of: #/\. (?=[A-Z0-9])/#) {
            let end = text.index(after: boundary.range.lowerBound)
            result.append(String(text[start..<end]))
            start = boundary.range.upperBound
        }
        result.append(String(text[start...]))
        return result
    }

    // MARK: - Finding the Key of a Text

    /// An English text with gaps, cut at its gaps.
    /// Several words in small letters, not a name such as `Advanced Micro Devices`.
    private static func isProse(_ text: Substring) -> Bool {
        text.split(separator: " ").count { $0.allSatisfy(\.isLowercase) && $0.count > 1 } > 1
    }

    private struct Template: Sendable {
        let key: String
        let pieces: [String]
        let literalLength: Int

        func captures(in text: String) -> [Substring]? {
            Self.captures(pieces[...], in: text[...])
        }

        private static func captures(_ pieces: ArraySlice<String>, in text: Substring) -> [Substring]? {
            guard let literal = pieces.first, text.hasPrefix(literal) else { return nil }
            let rest = text.dropFirst(literal.count)
            let remaining = pieces.dropFirst()
            guard let next = remaining.first else { return rest.isEmpty ? [] : nil }
            if next.isEmpty {
                return remaining.count == 1 && isValue(rest) ? [rest] : nil
            }
            // `5m`: letters that touch the gap belong to a number, not to the end of a word.
            let isUnit = next.first?.isLetter == true
            var from = rest.startIndex
            while let range = rest.range(of: next, range: from..<rest.endIndex) {
                let value = rest[..<range.lowerBound]
                if isValue(value), !isUnit || value.last?.isNumber == true, let others = captures(remaining, in: rest[range.lowerBound...]) {
                    return [value] + others
                }
                from = rest.index(after: range.lowerBound)
            }
            return nil
        }

        /// A value is short and stays inside its sentence.
        private static func isValue(_ text: Substring) -> Bool {
            !text.isEmpty && text.count <= 80 && text.firstMatch(of: #/\. [A-Z]/#) == nil
        }
    }

    private struct Book: Sendable {
        var exact: [String: String] = [:]
        var templates: [Template] = []
        var terms: [String: String] = [:]
        var types: [String: OrderMenuEntryId] = [:]
    }

    /// The gap of a text that holds IBKR's own words, by its place: what stands there is not written anew.
    private static let gapsOfIBKR = [
        "review.fact.changeRefused": 0, "review.fact.closeStoppedBecause": 1, "review.fact.errorCode": 1, "peek.fact.o.rejectedBecause": 0
    ]

    /// Texts that are filled where they are needed and never looked for in a finished line: nearly every line has room for them.
    static let filledInPlace: Set<String> = ["peek.fact.w.dividendOn", "peek.fact.o.filledOf"]

    /// Keys of earlier steps whose English text the domain and the broker also use.
    private static let sharedKeys = [
        "phrase.indexNotTradable", "phrase.heldAtIB", "phrase.outsideKeel", "phrase.cancelling", "phrase.arming",
        "phrase.gateLocked", "phrase.gateDisconnected", "phrase.gateServersAway", "phrase.gateViewOnly",
        "phrase.cancelledTodayOnly", "phrase.watchesWhileOpen", "phrase.makeOrderCondition", "ticket.ui.topOfBookOnlyNote",
        "start.question.unknown", "start.question.notKept", "ticket.hours.span",
        "ticket.tif.words.IOC", "ticket.tif.words.FOK", "ticket.tif.words.GTD", "ticket.tif.words.OPG",
        "ticket.what.limitOnOpen", "ticket.what.limitOnClose", "ticket.what.marketIfTouched", "ticket.what.trailingTouched",
        "ticket.what.stopLimitShort", "ticket.condition.isAbove", "ticket.condition.isBelow"
    ]

    private static let book: Book = {
        var book = Book()
        let english = Localizer.english, columnLabels = Set(PortfolioColumnId.allCases.map(\.label))
        for key in Localizer.allKeys(for: .english).sorted() {
            let parts = key.split(separator: ".")
            let isShared = sharedKeys.contains(key)
            guard parts.count >= 3 || isShared, !filledInPlace.contains(key) else { continue }
            let text = english.string(key)
            if parts[1] == "term" {
                book.terms[text] = key
            } else if parts[1] == "fact" || isShared || key.hasPrefix("session.toolbar.") {
                let pieces = text.components(separatedBy: "%@").map { $0.replacing("%%", with: "%") }
                if pieces.count == 1 {
                    book.exact[pieces[0]] = key
                } else {
                    book.templates.append(
                        Template(key: key, pieces: pieces, literalLength: pieces.reduce(0) { $0 + $1.count })
                    )
                }
            } else if key.hasPrefix("portfolio.column."), parts.count == 3, columnLabels.contains(text), book.exact[text] == nil {
                // `Moved Diluted cost.`: a note names a column as the head of the table does (A111).
                book.exact[text] = key
            }
        }
        book.templates.sort { ($0.literalLength, $1.key) > ($1.literalLength, $0.key) }
        for entry in OrderMenu.entries {
            book.types[entry.phrase] = entry.id
            book.types[entry.label] = entry.id
            book.types[entry.label.lowercased()] = entry.id
            // `a market order`: the article and the last word often stand outside the gap of a template.
            if let match = entry.phrase.wholeMatch(of: #/an? (.+) order/#) {
                book.types[String(match.1)] = entry.id
            }
        }
        return book
    }()
}
