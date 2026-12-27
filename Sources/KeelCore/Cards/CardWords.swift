import Foundation
import KeelDomain

/// Everything that a page of the design needs to draw one card, already in the words of the app's language (`card.js`, `keel.show`).
/// What the person switched off is not in it.
public struct CardPage: Sendable, Hashable, Encodable {
    /// The texts and numbers of the card; the names are those of the design.
    public struct Card: Sendable, Hashable, Encodable {
        public struct Path: Sendable, Hashable, Encodable {
            /// The price paid and the price got.
            public var a: Double, b: Double
            /// Open, high, low and close.
            public var bars: [[Double]]?
            /// The candles are on their way.
            public var wait: Bool
        }

        public var title = "", sub = "", tag = "", unit = "", res = ""
        public var l1 = "", v1 = "", l2 = "", v2 = "", l3 = "", n3 = "", u3 = "", v3 = "", h3 = ""
        public var qty = "", qk = ""
        public var from = "", to = "", span = "", date = ""
        /// `nil`: the amount is the large number.
        public var pct: Double?
        /// The large number, its sign apart.
        public var num: [String] = ["", ""]
        /// The amount beside a percentage; empty when it is switched off.
        public var amtText = ""
        /// For the way a drawing goes, never for a text.
        public var amt: Double = 0
        /// The line under the title is the name of a company: only that one may be shortened.
        public var named = false
        public var prices = false, live = false, short = false
        public var path: Path?
        public var cum: [Double]?
        /// The course of the running day is on its way: no line until it is there.
        public var wait = false
    }

    public struct Options: Sendable, Hashable, Encodable {
        public var amt = true, qty = true, zh = false
        /// The mark of a paper account; the design draws it when it is not empty.
        public var paper = ""
        public var p1 = "", p2 = "", p3 = "", words = ""
        /// The words that belong to the drawing.
        public var x: [String: String] = [:]
        /// What VoiceOver reads instead of the picture.
        public var alt = ""
    }

    public var style: CardStyle
    public var card: Card
    public var options: Options
}

/// The words, numbers and days of a card (`design/r13/cards/CASES.md`).
struct CardWords {
    let localizer: Localizer
    let today: TradeDate
    let namedDay: TradeDate
    let schedule: SessionSchedule
    /// IB's name of a symbol.
    let company: (String) -> String

    init(
        localizer: Localizer,
        today: TradeDate,
        namedDay: TradeDate? = nil,
        schedule: SessionSchedule = .usEquities,
        company: @escaping (String) -> String
    ) {
        self.localizer = localizer
        self.today = today
        self.namedDay = namedDay ?? today
        self.schedule = schedule
        self.company = company
    }

    private var isChinese: Bool { localizer.language == .simplifiedChinese }
    private func t(_ key: String) -> String { localizer.string("cards.\(key)") }

    // MARK: Numbers

    static func money(_ value: Decimal) -> String { KeelFormat.exact(abs(value), digits: 2...2) }
    /// Of a share or a contract. Under a dollar two digits are not enough.
    static func price(_ value: Decimal) -> String { abs(value) < 1 ? KeelFormat.exact(abs(value), digits: 2...4) : money(value) }
    static func sign(_ value: Decimal) -> String { value > 0 ? KeelFormat.plusSign : value < 0 ? KeelFormat.minusSign : "" }

    /// `+1,998.00`; a result under half a cent has no sign.
    static func signedMoney(_ value: Decimal) -> String { (CardFacts.isFlat(value) ? "" : sign(value)) + money(value) }

    /// The sign and percentage: two digits under 0.1% (unsigned `"0.00%"` under 0.005%), one digit from 0.1% on.
    static func percent(_ value: Decimal) -> [String] {
        var magnitude = abs(value), roundedTwo = Decimal()
        NSDecimalRound(&roundedTwo, &magnitude, 2, .plain)
        if roundedTwo.isZero { return ["", "0.00%"] }
        if roundedTwo < Decimal(string: "0.1")! {
            return [sign(value), KeelFormat.exact(roundedTwo, digits: 2...2) + "%"]
        }
        return [sign(value), KeelFormat.exact(abs(value), digits: 1...1) + "%"]
    }

    static func quantity(_ value: Decimal) -> String { KeelFormat.exact(value, digits: 0...4) }

    /// The number and its word with the space between them, `["3", " days"]`.
    private func count(_ number: Decimal, _ thing: String) -> (String, String) {
        (Self.quantity(number), " " + t("\(thing).\(number == 1 ? "one" : "many")"))
    }

    // MARK: Days

    private func written(_ day: TradeDate, _ pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: isChinese ? "zh_Hans" : "en_US")
        formatter.timeZone = TradeDate.easternTimeZone
        formatter.dateFormat = t("format.\(pattern)")
        return formatter.string(from: day.easternDate(hour: 12, minute: 0))
    }

    func day(_ day: TradeDate) -> String { written(day, "day") }

    private func span(_ first: TradeDate, _ last: TradeDate) -> String {
        first == last ? day(first) : "\(day(first)) \u{2192} \(day(last))"
    }

    private func clock(_ moment: Date) -> String {
        // Result cards stay in New York time regardless of Time zone; only 12h/24h follows Time format (`TIME.md` §2, A161).
        let nyClock = ShownClock(zone: .newYork, format: localizer.clock.format)
        return localizer.format("cards.eastern", nyClock.time(of: moment))
    }

    // MARK: The Card

    /// - Parameters:
    ///   - now: the moment that a live card names.
    ///   - candles: `nil` when there are none, or while they are on their way.
    func page(
        _ facts: CardFacts, style: CardStyle, choices: CardChoices, isPaper: Bool, isDemo: Bool = false, now: Date, candles: [Bar]? = nil, isWaiting: Bool = false
    ) -> CardPage {
        let isBig = facts.percent == nil
        let showsAmount = isBig || choices.showsAmount, showsQuantity = facts.quantity != nil && choices.showsQuantity
        let calendarDay = TradeDate(easternCalendarDateOf: now)
        var card = CardPage.Card()
        card.title = title(facts)
        card.sub = subtitle(facts, calendarDay: calendarDay)
        card.named = switch facts.subtitle {
        case .company, .allTrades, .notSold(_, nil), .notBoughtBack(_, nil): true
        default: false
        }
        card.tag = facts.tag.map { t("tag.\($0)") } ?? ""
        card.short = facts.isShort
        card.live = facts.isLive
        card.unit = facts.amountKind == .realizedOfPeriod ? t("unit.realized") : "USD"
        card.res = t("result.\(facts.amountKind == .realizedOfPeriod ? .realized : facts.amountKind)")
        let lines = facts.lines.map { line($0, of: facts.unit) }
        if lines.count == 3 {
            (card.l1, card.v1, card.l2, card.v2) = (lines[0].label, lines[0].number + lines[0].unit, lines[1].label, lines[1].number + lines[1].unit)
            (card.l3, card.n3, card.u3, card.v3) = (lines[2].label, lines[2].number, lines[2].unit, lines[2].number + lines[2].unit)
            card.h3 = lines[2].sentence ?? "\(lines[2].label) \(card.v3)"
        }
        if let quantity = facts.quantity, showsQuantity {
            let (number, unit) = count(quantity, facts.unit == .shares ? "share" : "contract")
            card.qty = number + unit
            card.qk = t(facts.unit == .shares ? "shares" : "contracts")
        }

        card.pct = facts.percent.map { NSDecimalNumber(decimal: $0).doubleValue }
        card.num = facts.percent.map(Self.percent) ?? [CardFacts.isFlat(facts.amount) ? "" : Self.sign(facts.amount), Self.money(facts.amount)]
        if !isBig, showsAmount { card.amtText = Self.signedMoney(facts.amount) }
        // Without the amount only its direction goes to the page.
        let amount = NSDecimalNumber(decimal: facts.amount).doubleValue
        card.amt = showsAmount ? amount : amount == 0 ? 0 : amount > 0 ? 1 : -1

        let shownLast: TradeDate = if facts.title == .today {
            calendarDay
        } else if facts.isLive {
            facts.writtenLastDay != facts.lastDay ? facts.writtenLastDay : schedule.namedDay(at: now)
        } else {
            facts.writtenLastDay
        }
        let shownFirst = facts.writtenFirstDay.map { min($0, shownLast) }
        let last = day(shownLast)
        card.from = shownFirst.map(day) ?? t("earlier")
        card.to = last
        card.span = shownFirst.map { span($0, shownLast) } ?? last
        card.date = last
        if facts.title == .today {
            card.from = last
            card.to = clock(now)
            card.span = last + (isChinese ? " " : ", ") + card.to
        }

        switch facts.path {
        case .prices(let from, let to):
            card.prices = true
            card.path = CardPage.Card.Path(
                a: NSDecimalNumber(decimal: from).doubleValue, b: NSDecimalNumber(decimal: to).doubleValue,
                bars: candles?.map { [$0.open, $0.high, $0.low, $0.close] }, wait: isWaiting
            )
        case .results(let sums):
            let values = sums.map { NSDecimalNumber(decimal: $0).doubleValue }
            // Without the amount the curve keeps its shape and loses its size.
            let most = values.map(abs).max() ?? 0
            card.wait = isWaiting
            card.cum = showsAmount || most == 0 ? values : values.map { $0 / most }
        }

        var options = CardPage.Options()
        (options.amt, options.qty, options.zh) = (choices.showsAmount, choices.showsQuantity, isChinese)
        let tag = isDemo ? localizer.string("toolbar.demo") : isPaper ? t("paper") : ""
        options.paper = tag
        (options.p1, options.p2, options.p3) = (t("ticket.from"), t("ticket.to"), t("ticket.hold"))
        let hasSign = !card.num[0].isEmpty
        options.words = words(facts, style: style, hasSign: hasSign)
        options.x = drawn(style, isLive: facts.isLive, isFlat: !hasSign)
        options.alt = spoken(facts, card: card, style: style, tag: tag)
        return CardPage(style: style, card: card, options: options)
    }

    static func name(of style: CardStyle, _ localizer: Localizer) -> String { localizer.string("cards.style.\(style.number)") }

    /// What the card says, without a word about what is switched off.
    private func spoken(_ facts: CardFacts, card: CardPage.Card, style: CardStyle, tag: String) -> String {
        let number = card.num.joined() + (facts.percent == nil ? " USD" : "")
        let lines = [(card.l1, card.v1), (card.l2, card.v2)].map { "\($0.0) \($0.1)" } + [card.h3]
        let parts = [card.title, card.tag, card.sub, number, card.amtText.isEmpty ? "" : "\(card.res) \(card.amtText) USD", card.qty]
            + lines + [card.span, tag]
        return localizer.format("cards.spoken", Self.name(of: style, localizer), parts.filter { !$0.isEmpty }.spokenList())
    }

    private func words(_ facts: CardFacts, style: CardStyle, hasSign: Bool) -> String {
        guard !style.isQuiet else { return "" }
        if !hasSign { return t("mood.flat") }
        if let mood = facts.mood { return t("mood.\(mood)") }
        // The letter of the postage stamp has arrived; what is not over yet borrows the words of the journal.
        let number = facts.isLive && style.number == 25 ? 26 : style.number
        return t("words.\(number).\(facts.isGain ? "gain" : "loss")")
    }

    private func drawn(_ style: CardStyle, isLive: Bool, isFlat: Bool) -> [String: String] {
        let start = "cards.drawn.\(style.number)."
        var words: [String: String] = [:]
        for key in Self.drawnKeys where key.hasPrefix(start) { words[String(key.dropFirst(start.count))] = localizer.string(key) }
        if isFlat {
            let flatStart = "cards.drawn.flat.\(style.number)."
            for key in Self.drawnKeys where key.hasPrefix(flatStart) { words[String(key.dropFirst(flatStart.count))] = localizer.string(key) }
        }
        // The stamp of the journal says ashore or afloat; a card that is not over is still at sea.
        if isLive, style.number == 26 { for key in words.keys { words[key] = t("atSea") } }
        return words
    }

    private static let drawnKeys = Localizer.allKeys(for: .english).filter { $0.hasPrefix("cards.drawn.") }

    private func title(_ facts: CardFacts) -> String {
        switch facts.title {
        case .symbol(let symbol): symbol
        case .today: t("today")
        case .month(let day): written(day, "month")
        case .year(let year): String(year)
        case .allTime: t("allTime")
        case .days: t("theseDays")
        }
    }

    private func subtitle(_ facts: CardFacts, calendarDay: TradeDate) -> String {
        func held(_ symbol: String, _ strike: Decimal?, _ end: String) -> String {
            let what = strike.map { localizer.format("cards.strike", Self.quantity($0)) } ?? company(symbol)
            return "\(what) \u{00B7} \(t(end))"
        }
        return switch facts.subtitle {
        case .company(let symbol): company(symbol)
        case .option(let strike, let expiry):
            localizer.slotted("cards.option", ["strike": Self.quantity(strike), "expiry": written(expiry, "expiry")])
        case .allTrades(let symbol): "\(company(symbol)) \u{00B7} \(t("allTrades"))"
        case .notSold(let symbol, let strike): held(symbol, strike, "notSold")
        case .notBoughtBack(let symbol, let strike): held(symbol, strike, "stillOpen")
        case .day(let tradeDay):
            if tradeDay == calendarDay {
                written(tradeDay, "longDay")
            } else {
                localizer.format("cards.tradeDate", written(tradeDay, tradeDay.year == calendarDay.year ? "tradeDate" : "tradeDateYear"))
            }
        case .accountReturn: t("accountReturn")
        case .yearOfMonth(let year): String(year)
        case .soFar: t("soFar")
        case .span: facts.writtenFirstDay.map { span($0, facts.writtenLastDay) } ?? day(facts.writtenLastDay)
        }
    }

    private struct Line {
        var label: String
        var number: String
        var unit = ""
        /// Where the label and the value would say something twice.
        var sentence: String?
    }

    private func line(_ line: CardLine, of unit: CardFacts.Unit) -> Line {
        func price(_ key: String, _ value: Decimal) -> Line { Line(label: t(key), number: Self.price(value)) }
        func rest(_ key: String, _ value: Decimal) -> Line {
            let (number, unit) = count(value, unit == .shares ? "share" : "contract")
            return Line(label: t(key), number: number, unit: unit)
        }
        func best(_ symbol: String, _ percent: Decimal?) -> Line {
            Line(label: t("bestTrade"), number: symbol, unit: percent.map { " " + Self.percent($0).joined() } ?? "", sentence: nil)
        }
        switch line {
        case .boughtAt(let value): return price("boughtAt", value)
        case .averageCost(let value): return price("averageCost", value)
        case .shortedAt(let value): return price("shortedAt", value)
        case .premiumReceived(let value): return price("premiumReceived", value)
        case .soldAt(let value): return price("soldAt", value)
        case .coveredAt(let value): return price("coveredAt", value)
        case .boughtBackAt(let value): return price("boughtBackAt", value)
        case .atExpiry(let value): return Line(label: t("atExpiry"), number: value.map(Self.price) ?? t("worthless"))
        case .lastPrice(let value): return price("lastPrice", value)
        case .held(let days):
            guard days > 0 else { return Line(label: t("held"), number: t("sameDay"), sentence: t("sameDay.sentence")) }
            let (number, unit) = count(Decimal(days), "day")
            return Line(label: t("held"), number: number, unit: unit)
        case .stillHeld(let value): return rest("stillHeld", value)
        case .stillShort(let value): return rest("stillShort", value)
        case .commission(let value): return Line(label: t("commission"), number: (value < 0 ? KeelFormat.minusSign : "") + Self.money(value))
        case .dilutedCost(let value): return Line(label: t("dilutedCost"), number: (value < 0 ? KeelFormat.minusSign : "") + Self.price(value))
        case .expires(let day): return Line(label: t("expires"), number: written(day, "expiry"))
        case .changeToday(let value): return Line(label: t("today"), number: value.map { Self.percent($0).joined() } ?? HistoryWords.nothing)
        case .trades(let number): return Line(label: t("trades"), number: Self.quantity(Decimal(number)))
        case .stocks(let number): return Line(label: t("stocks"), number: Self.quantity(Decimal(number)))
        case .positions(let number): return Line(label: t("positions"), number: Self.quantity(Decimal(number)))
        case .over(let days):
            guard days > 0 else { return Line(label: t("over"), number: t("sameDay"), sentence: t("sameDay")) }
            let (number, unit) = count(Decimal(days), "day")
            return Line(label: t("over"), number: number, unit: unit)
        case .bestTrade(let symbol, let percent):
            var line = best(symbol, percent)
            line.sentence = "\(t("bestTrade.short")) \(line.number)\(line.unit)"
            return line
        case .noBestTrade(let anythingClosed):
            return Line(label: t("bestTrade"), number: "\u{2014}", sentence: t(anythingClosed ? "noGain" : "nothingSold"))
        case .bestToday(let symbol, let percent):
            var line = best(symbol, percent)
            line.label = t("bestToday")
            return line
        case .noBestToday: return Line(label: t("bestToday"), number: "\u{2014}", sentence: t("noGainToday"))
        }
    }

    // MARK: What a Card Is About

    /// The line of the pop-up: `NVDA, sold Sep 20, 2026`.
    func name(of subject: CardSubject, facts: CardFacts) -> String {
        func instrument() -> String {
            guard case .symbol(let symbol) = facts.title else { return "" }
            let right = facts.tag == .put || facts.tag == .shortPut ? "P" : "C"
            switch facts.subtitle {
            case .option(let strike, let expiry): return "\(symbol) \(written(expiry, "expiry")) \(Self.quantity(strike))\(right)"
            case .notSold(_, let strike?), .notBoughtBack(_, let strike?): return "\(symbol) \(Self.quantity(strike))\(right)"
            default: return symbol
            }
        }
        switch subject {
        case .trade:
            let isExpiry = facts.lines.contains { if case .atExpiry = $0 { true } else { false } }
            let end = isExpiry ? "expired" : !facts.isShort ? "sold" : facts.unit == .contracts ? "boughtBack" : "covered"
            let when = facts.writtenLastDay == namedDay ? t("about.today") : day(facts.writtenLastDay)
            return localizer.slotted("cards.about.\(end)", ["what": instrument(), "when": when])
        case .position: return localizer.slotted(facts.isShort ? "cards.about.open" : "cards.about.held", ["what": instrument()])
        case .stock(let symbol): return localizer.slotted("cards.about.stock", ["what": symbol])
        case .today: return t("about.live")
        case .month: return t("about.month")
        case .year(let year): return String(year)
        case .allTime: return t("allTime")
        case .days(let days): return span(days.lowerBound, days.upperBound)
        }
    }
}
