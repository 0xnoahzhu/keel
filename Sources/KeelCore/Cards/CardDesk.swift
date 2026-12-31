import Foundation
import KeelDomain

extension MarketSurface {
    /// The daily candles of the card in the window Make Card.
    static let cards = MarketSurface("cards")
}

/// What the window Make Card shows (`PLAN.md` `A61`): what the card is about, its look, and whether its candles are there.
public struct CardWindowModel: Sendable, Hashable {
    public struct Choice: Sendable, Hashable {
        public let subject: CardSubject
        public let name: String
    }

    public enum Candles: Sendable, Hashable {
        case notNeeded
        case waiting
        case ready
        /// Why the styles that draw them are dimmed.
        case none(String)
    }

    public let subject: CardSubject
    /// What fits the place the window was opened from, then today and the running periods, then what is over.
    public let choices: [[Choice]]
    public let page: CardPage
    /// Why the look on show is not the one that was chosen.
    public let insteadReason: String?
    public let isLive: Bool
    public let candles: Candles
    public let showsAmount: Bool
    /// Why the amount cannot be switched off.
    public let amountReason: String?
    public let showsQuantity: Bool
    public let quantityReason: String?
    public let isAboutContracts: Bool

    /// The look on show. When the one that was chosen cannot draw this card, it is the first one that can; the choice stays.
    public var style: CardStyle { page.style }
    public var name: String { choices.joined().first { $0.subject == subject }?.name ?? "" }

    /// Why this style cannot draw the card.
    public func reason(against style: CardStyle) -> String? {
        if style.drawsCandles, case .none(let reason) = candles { return reason }
        return nil
    }
}

/// Keeps the window Make Card: what it was opened for and what the person chose in it.
@MainActor
public final class CardDesk {
    public static let sheetId = "cards"

    private unowned let store: KeelStore
    private var subject: CardSubject?
    /// What belongs to the place the window was opened from.
    private var context: [CardSubject] = []
    /// When a History period's counted trade-date range differs from its written days (e.g. Last 3 Months or right-edge mark on a weekend).
    private var contextCounted: [CardSubject: ClosedRange<TradeDate>] = [:]
    private var isAsking = false

    private struct BookKey: Hashable {
        let revision: Int
        let fills: [String]
        let turned: [String: Decimal]
        let account: AccountNumber?
        let today: TradeDate
        let namedDay: TradeDate
        let schedule: SessionSchedule
    }
    private var kept: (key: BookKey, book: CardBook)?
    /// What does not change with the market: worked out once for a book, and not again at every price.
    private var settled: [CardSubject: CardFacts?] = [:]

    init(store: KeelStore) {
        self.store = store
    }

    // MARK: - The Facts

    /// A replay does not change the page History (`A89`); on every other page the replay moment is "now" (`A200`).
    private var isInReplay: Bool { store.replayEngine.isReplaying && store.navigation.page != .history }
    private var now: Date { isInReplay ? store.replayEngine.moment.timestamp : store.clock.now }
    private var schedule: SessionSchedule {
        let s = store.marketSchedule
        return s.hasEarlySession ? s : .usEquities
    }
    private var today: TradeDate { schedule.tradeDate(at: now) }
    private var namedDay: TradeDate { schedule.namedDay(at: now) }

    /// On the page History the trades that it shows, which can be those of another account than the one of the login.
    private var history: TradeHistory.Content {
        store.navigation.page == .history ? store.tradeHistory.shown : store.tradeHistory.content
    }

    private var isOfOtherAccount: Bool {
        guard let account = history.account, let shown = store.shownAccount else { return false }
        return account != shown
    }

    /// The history with the fills of today, which are in no statement yet.
    var book: CardBook {
        let history = history, isOther = isOfOtherAccount, schedule = schedule, today = today, namedDay = namedDay
        let fills = isInReplay || isOther ? [] : store.liveExecutions.filter { store.shownAccount == nil || $0.accountId == store.shownAccount }
        let turned = fills.isEmpty ? [:] : CardClosings.turning(fills: fills, positions: store.livePositions)
        let key = BookKey(
            revision: store.tradeHistory.revision, fills: fills.map { "\($0.id)|\($0.realizedPnL ?? 0)|\($0.commission ?? 0)" }, turned: turned,
            account: isOther ? history.account : store.shownAccount, today: today, namedDay: namedDay, schedule: schedule
        )
        if let kept, kept.key == key { return kept.book }
        // Use the same statement + kept-fill + live-fill deduplication as History (`TradeSums.joined`), keeping closing codes for `CardClosings`.
        let joined = TradeSums.joined(
            statements: history.effectiveStatementTrades,
            keptFills: history.keptFills,
            fills: fills,
            schedule: schedule
        )
        var turnedTrades: [RecordedTrade.ID: Decimal] = [:]
        let allTrades = joined.trades.map { trade -> RecordedTrade in
            if let fillId = joined.fills[trade.id] {
                turnedTrades[trade.id] = turned[fillId]
                return RecordedTrade(
                    account: trade.account, contract: trade.contract, time: trade.time, tradeDate: trade.tradeDate,
                    signedQuantity: trade.signedQuantity, price: trade.price, amount: trade.amount, commission: trade.commission,
                    realizedProfit: trade.realizedProfit, codes: [trade.realizedProfit == nil ? "O" : "C"], number: trade.number
                )
            }
            return trade
        }
        let book = CardBook(trades: allTrades, returns: history.returns, turned: turnedTrades, today: today, namedDay: namedDay, schedule: schedule)
        kept = (key, book)
        settled = [:]
        return book
    }

    private var account: CardAccount {
        guard !isOfOtherAccount, !store.replayEngine.isReplaying, store.isPortfolioKnown else { return CardAccount() }
        let figures = store.liveAccount
        let closes = store.livePositions.compactMap { position -> (String, Double)? in
            let contract = position.contract
            let quote = contract.kind == .option ? store.quote(for: contract) : store.equityOrIndexQuote(forSymbol: contract.symbol)
            return quote?.previousClose.map { (position.id, $0) }
        }
        return CardAccount(
            positions: store.livePositions, dayResult: store.knownDayPnL.flatMap(Self.decimal),
            netLiquidation: figures.flatMap { Self.decimal($0.netLiquidation) },
            dilutedCosts: store.livePositions.reduce(into: [:]) { $0[$1.id] = store.dilutedCost(of: $1)?.cost?.perShare },
            previousCloses: Dictionary(closes) { first, _ in first }
        )
    }

    private static func decimal(_ value: Double) -> Decimal? { value.isFinite ? Decimal(string: String(value)) : nil }

    private func facts(_ subject: CardSubject, _ account: CardAccount) -> CardFacts? {
        let book = book
        switch subject {
        case .today, .position: return try? book.facts(subject, account: account).get()
        default: break
        }
        if let known = settled[subject] { return known }
        let facts: CardFacts? = if case .days(let shown) = subject, let counted = contextCounted[subject] {
            try? book.facts(days: shown, counted: counted).get()
        } else {
            try? book.facts(subject).get()
        }
        settled[subject] = .some(facts)
        return facts
    }

    private var words: CardWords {
        CardWords(localizer: store.localizer, today: today, namedDay: namedDay, schedule: schedule) { [store] symbol in store.companyName(forSymbol: symbol) }
    }

    // MARK: - Opening

    /// Whether a trade of the history closed something.
    public func hasCard(_ trade: RecordedTrade.ID) -> Bool { facts(.trade(trade), CardAccount()) != nil }

    /// Why a fill has no card; `nil` when it has one. Asked for every row at every price, so it looks at the fill alone.
    func refusal(of fill: OrderExecution) -> String? {
        if store.replayEngine.isReplaying { return store.localizer.string("cards.refused.replay") }
        // The commission report brings both; one that names no result belongs to a trade that opened something.
        if fill.realizedPnL == nil, fill.commission == nil { return store.localizer.string("cards.refused.noResultYet") }
        return (fill.realizedPnL ?? 0) == 0 ? store.localizer.string("cards.refused.opensOnly") : nil
    }

    /// The same for something that is held.
    func refusal(ofPosition id: String) -> String? {
        if store.replayEngine.isReplaying { return store.localizer.string("cards.refused.replay") }
        let position = store.livePositions.first { $0.id == id }
        return position?.marketPrice == nil || position?.unrealizedPnL == nil ? store.localizer.string("cards.refused.noPrice") : nil
    }

    private func trade(ofFill id: String) -> RecordedTrade.ID? {
        guard let fill = store.liveExecutions.first(where: { $0.id == id }),
              let trade = RecordedTrade(fill, tradeDate: schedule.tradeDate(at: fill.timestamp)) else { return nil }
        if hasCard(trade.id) { return trade.id }
        // The statement of the day is there already. It writes one line for all fills of an order.
        return book.trades.filter {
            $0.tradeDate == trade.tradeDate && $0.side == trade.side && $0.contract.isSame(as: trade.contract) && hasCard($0.id)
        }.min { abs($0.time.timeIntervalSince(trade.time)) < abs($1.time.timeIntervalSince(trade.time)) }?.id
    }

    /// File › Make Card…, and the button on History: about what is selected or chosen on the page, or about today.
    func open() {
        var wanted: CardSubject?
        if store.navigation.page == .history { return openForHistory() }
        switch store.navigation.page == .portfolio ? store.selection : nil {
        case .trade(let id): wanted = .trade(id)
        case .fill(let id): wanted = trade(ofFill: id).map(CardSubject.trade)
        case .position(let id): wanted = .position(id)
        default: break
        }
        open(about: wanted, symbol: store.navigation.page == .trade ? store.activeSymbol : nil)
    }

    /// The trade that is selected, else the stock that is picked, else the days on show.
    private func openForHistory() {
        let history = store.tradeHistory, page = history.page, shown = history.viewModel(localizer: store.localizer)
        let trade: RecordedTrade.ID? = switch store.selection {
        case .trade(let id): id
        case .fill(let id): trade(ofFill: id)
        default: nil
        }
        let days: CardSubject = if let marked = shown.marked { .days(marked) } else {
            switch page.period {
            case .allTime: .allTime
            case .today: .today
            case .thisMonth: .month
            case .year(let year): .year(year)
            case .lastThreeMonths, .dates: .days(shown.days)
            }
        }
        var countedMap: [CardSubject: ClosedRange<TradeDate>] = [:]
        if case .days(let shownRange) = days, shown.countedDays != shownRange {
            countedMap[days] = shown.countedDays
        }
        let wanted = [trade.map(CardSubject.trade), page.stock.map(CardSubject.stock), days].compactMap(\.self)
        contextCounted = countedMap
        settled = [:]
        let account = account
        open(about: wanted.first { facts($0, account) != nil }, symbol: page.stock, also: wanted, counted: countedMap)
    }

    public func openForFill(_ id: String) { open(about: trade(ofFill: id).map(CardSubject.trade), symbol: nil) }

    public func open(about wanted: CardSubject?) { open(about: wanted, symbol: nil) }

    private func open(
        about wanted: CardSubject?, symbol: String?, also: [CardSubject] = [],
        counted: [CardSubject: ClosedRange<TradeDate>] = [:]
    ) {
        guard !store.isLocked else { return }
        if contextCounted != counted {
            contextCounted = counted
            settled = [:]
        }
        let account = account
        context = wanted.map { [$0] } ?? []
        var symbol = symbol
        switch wanted {
        case .trade(let id): symbol = book.trades.first { $0.id == id }?.contract.symbol
        case .position(let id): symbol = account.positions.first { $0.id == id }?.contract.symbol
        default: break
        }
        if let symbol {
            context.append(.stock(symbol))
            if let held = account.positions.first(where: { $0.contract.symbol == symbol && $0.contract.option == nil }) { context.append(.position(held.id)) }
        }
        context += also
        let all = subjects(account).joined()
        guard let first = wanted.flatMap({ all.contains($0) ? $0 : nil }) ?? all.first(where: { $0 == .today }) ?? all.first else {
            store.presentT16ConfirmationAlert(ConfirmationAlertOverlay(
                kind: .informational, title: store.localizer.string("cards.nothing"), message: store.localizer.string("cards.nothing.text"),
                buttons: [AlertButtonSpec(id: "ok", title: store.localizer.string("cards.ok"), role: .default)]
            ))
            return
        }
        subject = first
        store.openSheet(Self.sheetId)
    }

    public func close() { store.closeSheet(Self.sheetId) }

    /// The window is gone: nobody looks at its candles any more. Behind the lock it only waits, and comes back with the same card.
    public func closed() {
        if store.overlays.sheet?.id != Self.sheetId { (subject, context, contextCounted, kept, settled) = (nil, [], [:], nil, [:]) }
        guard isAsking else { return }
        isAsking = false
        store.market.release(.cards)
    }

    // MARK: - Choosing

    /// What a card can be made of here, each once.
    private func subjects(_ account: CardAccount) -> [[CardSubject]] {
        var seen = Set<CardSubject>()
        let years = book.years, always: [[CardSubject]] = [[.today, .month], years.map { .year($0) } + (years.isEmpty ? [] : [.allTime])]
        return ([context.filter { !always.joined().contains($0) }] + always).map { group in
            group.filter { seen.insert($0).inserted && facts($0, account) != nil }
        }.filter { !$0.isEmpty }
    }

    public func choose(_ next: CardSubject) {
        guard next != subject, facts(next, account) != nil else { return }
        subject = next
        store.bumpForCards()
    }

    public func choose(_ style: CardStyle) async { await keep { $0.style = style } }
    public func showAmount(_ shows: Bool) async { await keep { $0.showsAmount = shows } }
    public func showQuantity(_ shows: Bool) async { await keep { $0.showsQuantity = shows } }

    private func keep(_ change: (inout CardChoices) -> Void) async {
        var choices = store.settings.cardChoices
        change(&choices)
        guard choices != store.settings.cardChoices else { return }
        await store.setCardChoices(choices)
    }

    private var cardAccount: AccountNumber? {
        store.navigation.page == .history ? history.account ?? store.shownAccount : store.shownAccount ?? history.account
    }

    // MARK: - The Window

    /// `nil` when nothing is left to show, for example after the history was removed.
    public func model() -> CardWindowModel? {
        let words = words, account = account
        let groups = subjects(account)
        guard let subject = subject.flatMap({ wanted in groups.joined().contains(wanted) ? wanted : nil }) ?? groups.first?.first,
              var facts = facts(subject, account) else { return nil }
        // The course of the running day, as the time line draws it. Without one no style draws a straight line that looks like it (A117).
        let course = subject == .today ? store.replayEngine.courseOfToday().compactMap(Self.decimal) : []
        if course.count > 1 { facts.path = .results([0] + course + [facts.amount]) }
        var (candles, bars) = candles(facts, subject)
        if subject == .today, course.count < 2 {
            candles = store.replayHistorySource?.isTodaysCourseOnItsWay == true ? .waiting : .none(store.localizer.string("cards.candles.noCourse"))
        }
        let choices = store.settings.cardChoices
        var instead: String?
        if choices.style.drawsCandles, case .none(let reason) = candles { instead = reason }
        let style = instead == nil ? choices.style : CardStyle.all.first { !$0.drawsCandles } ?? choices.style
        let page = words.page(
            facts, style: style, choices: choices, isPaper: cardAccount?.mode == .paper, isDemo: store.isDemo && cardAccount == store.shownAccount,
            now: now, candles: bars, isWaiting: candles == .waiting
        )
        return CardWindowModel(
            subject: subject,
            choices: groups.map { group in
                group.compactMap { subject in
                    self.facts(subject, account).map { CardWindowModel.Choice(subject: subject, name: words.name(of: subject, facts: $0)) }
                }
            },
            page: page, insteadReason: instead, isLive: facts.isLive, candles: candles,
            showsAmount: facts.percent == nil || choices.showsAmount,
            amountReason: facts.percent == nil ? store.localizer.string("cards.amount.only") : nil,
            showsQuantity: facts.quantity != nil && choices.showsQuantity,
            quantityReason: facts.quantity == nil ? store.localizer.string("cards.quantity.none") : nil,
            isAboutContracts: facts.unit == .contracts
        )
    }

    /// The finished days from the purchase to the sale, out of what Keel has or IBKR gives.
    private func candles(_ facts: CardFacts, _ subject: CardSubject) -> (CardWindowModel.Candles, [Bar]?) {
        func none(_ key: String) -> (CardWindowModel.Candles, [Bar]?) { (.none(store.localizer.string("cards.candles.\(key)")), nil) }
        guard case .prices(_, let price) = facts.path else {
            ask(subject == .today ? store.replayHistorySource?.needsOfTodaysCourse() ?? [] : [])
            return (.notNeeded, nil)
        }
        let contract: Contract?
        switch subject {
        case .trade(let id): contract = book.trades.first { $0.id == id }?.contract.contract
        case .position(let id): contract = account.positions.first { $0.id == id }?.contract
        default: contract = nil
        }
        guard let first = facts.firstDay else { ask([]); return none("noPurchase") }
        guard let contract else { ask([]); return none("none") }
        if let expiry = contract.option.flatMap({ TradeDate(yyyymmdd: $0.expiry) }), expiry < today { ask([]); return none("expired") }
        // The candle of today is not finished.
        let last = min(facts.lastDay, schedule.previousTradingDay(before: today))
        guard last >= first else { ask([]); return none("tooNew") }

        var needs: Set<MarketNeed> = [.facts(contract.symbol)]
        let known = contract.option == nil ? store.knownContract(forSymbol: contract.symbol) : contract
        if let known { needs.insert(.closes(of: known, since: first, today: today)) }
        ask(needs)
        let isConnected = if case .connected = store.connectionState { true } else { false }
        guard let known else {
            if store.market.facts(contract.symbol).error != nil { return none("none") }
            return isConnected ? (.waiting, nil) : none("offline")
        }
        let reading = store.market.bars(.closes(of: known))
        if let bars = reading.value, reaches(bars, first) {
            let end = facts.isLive ? bars.last.flatMap { Self.decimal($0.close) } ?? price : price
            guard let days = CardCandles.candles(from: first, through: last, endingAt: end, in: bars) else { return none("none") }
            return (.ready, days)
        }
        if reading.error != nil { return none("none") }
        return isConnected ? (.waiting, nil) : none("offline")
    }

    /// Whether the series goes back to the first day. The same one can be there already, shorter, for a chart.
    private func reaches(_ bars: [Bar], _ first: TradeDate) -> Bool {
        guard let oldest = bars.first.map({ SessionSchedule.usEquities.tradeDate(at: $0.timestamp) }) else { return false }
        return oldest <= SessionSchedule.usEquities.nextTradingDay(after: first)
    }

    private func ask(_ needs: Set<MarketNeed>) {
        guard needs != store.market.needs(for: .cards) else { return }
        isAsking = !needs.isEmpty
        if needs.isEmpty { store.market.release(.cards) } else { store.market.setNeeds(needs, for: .cards) }
    }
}
