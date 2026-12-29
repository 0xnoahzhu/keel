import Foundation
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Everything that can come out of the bell in the tool bar, with the longest symbols, prices and names that occur (A191).
///
/// Whatever the store makes out of a sentence is made by the store itself: the note goes through `UndoStack`, the entry through
/// `tellOfEntry`. Only the words that hang on a state of the connection are put together here, and every `notice.` text of
/// `Localizable.strings` has to be among them: `keys` is what a sample used.
@MainActor
final class EveryNotice {
    /// Whose words they are.
    enum Origin: String { case keel, ibkr, person }

    struct Said {
        let place: String
        let notice: Notice
        let origin: Origin
    }

    private(set) var all: [Said] = []
    private(set) var keys: Set<String> = []
    private let store: KeelStore
    private var words: Localizer { store.localizer }
    private var number = 0

    private init(_ store: KeelStore) { self.store = store }

    /// Has `store` say all of it. The store has started and speaks one language.
    static func collected(from store: KeelStore) async throws -> EveryNotice {
        store.noticeDesk.hasTipped = true
        let every = EveryNotice(store)
        every.stated()
        try every.orders()
        try every.entries()
        try await every.notes()
        return every
    }

    // MARK: - Samples

    static let stock = "GOOGL"
    /// Five letters, a day of two digits and a strike of six characters.
    static func option() throws -> Contract { try CanonicalMarket.optionContract(underlying: stock, expiry: "20261218", strike: 1002.5, right: .put) }

    /// A combination, bought at a net price.
    static func combination() throws -> OrderDraft {
        let legs = try [(1000.0, OrderSide.sell), (1002.5, .buy)].map { strike, side in
            try ComboOrderLeg(
                conId: Int(strike), ratio: 1, side: side,
                contract: CanonicalMarket.optionContract(underlying: stock, expiry: "20261218", strike: strike, right: .call)
            )
        }
        return OrderDraft(
            contract: try Contract.stock(stock), comboLegs: legs, comboName: "Bear call spread", side: .buy, orderType: "LMT", quantity: 10,
            limitPrice: -12.45, tif: .gtc, tradingHours: .regular
        )
    }

    /// Every kind of order, of a stock and of an option, with prices of four digits.
    static func drafts() throws -> [OrderDraft] {
        let share = try Contract.stock(stock), option = try option()
        func quote(_ last: Double) -> Quote { Quote(symbol: stock, last: last, bid: last - 0.05, ask: last + 0.05, bidSize: 100, askSize: 100) }
        var drafts = OrderMenuEntryId.allCases.flatMap { type in
            [(share, 1_240.5), (option, 112.4)].flatMap { contract, last in
                [OrderSide.buy, .sell].map { OrderDraft.fresh(contract: contract, side: $0, menuType: type, quote: quote(last), defaultTif: .gtc) }
            }
        }
        drafts.append(try combination())
        return drafts
    }

    // MARK: - Taking

    private func t(_ key: String) -> String { keys.insert(key); return words.string(key) }
    private func f(_ key: String, _ arguments: String...) -> String {
        keys.insert(key)
        return arguments.enumerated().reduce(words.string(key)) { text, argument in
            guard let place = text.range(of: "%@") ?? text.range(of: "%\(argument.offset + 1)$@") else { return text }
            return text.replacingCharacters(in: place, with: argument.element)
        }
    }

    private func add(_ place: String, _ title: String, _ text: String = "", shorter: String? = nil, act: String? = nil, _ origin: Origin = .keel) {
        number += 1
        all.append(Said(
            place: place,
            notice: Notice(
                id: "every-\(number)", tone: .warning, symbolName: "exclamationmark.triangle", title: KeelStore.withoutStop(title),
                text: KeelStore.withoutStop(text), shorter: shorter, act: act == nil ? nil : .reconnect, actTitle: act ?? "", goal: .orders
            ),
            origin: origin
        ))
    }

    /// What the store has said since `before`.
    private func take(_ place: String, _ origin: Origin, since before: String?) {
        guard let last = store.toldNotices.last, last.id != before else { return }
        all.append(Said(place: place, notice: last, origin: origin))
    }

    // MARK: - States and Single Words

    private func stated() {
        let off = t("notice.connection.off"), reconnect = t("notice.connection.reconnect")
        let time = "12:52 PM"
        add("connecting", t("notice.connection.connecting"))
        add("no address", off, t("notice.connection.noAddress"), act: t("notice.connection.setUp"))
        for key in [
            "files", "pressConnect", "afterReset", "trying", "why.refused", "why.noAnswer", "why.unknownName", "why.localNetwork", "why.endedAtOnce",
            "why.namedNoAccount", "why.serversAway", "why.clientNumberInUse", "why.notPaper", "why.tooOld", "why.notInDollars",
        ] { add("lost, \(key)", off, t("notice.connection.\(key)"), act: reconnect) }
        add("lost, since", off, f("notice.connection.since", time), act: reconnect)
        add("lost, attempt", off, f("notice.connection.attempt", time, "188"), shorter: f("notice.connection.attempt.short", time, "188"), act: reconnect)
        add("lost, failed", off, f("notice.connection.failed", time, "188"), shorter: f("notice.connection.failed.short", "188"), act: reconnect)
        add("quotes paused", t("notice.quotes.title"), t("notice.quotes.text"))

        // Two of these stand side by side at most.
        let back = t("notice.back.title")
        for key in ["nothing", "searching", "notLookedUp"] { add("back, \(key)", back, t("notice.back.\(key)")) }
        let parts = [
            t("notice.back.orderLost"), f("notice.back.fills", "28"), f("notice.back.alerts", "28"), t("notice.back.fillsNotRead"),
            f("notice.back.notChecked", "28"), t("notice.back.fills.one"), t("notice.back.alerts.one"), t("notice.back.notChecked.one"),
        ]
        for (place, one) in parts.enumerated() {
            add("back, one part", back, one)
            for other in parts[(place + 1)...] { add("back, two parts", back, "\(one) \u{00B7} \(other)") }
        }

        let account = f("notice.account.title", AccountNumber("DU0000000").masked)
        for key in ["text", "kept", "stillHere"] { add("account, \(key)", account, t("notice.account.\(key)")) }
        add("alerts of this Gateway", t("notice.alerts.title"), t("notice.alerts.text"))
        add("found, one", t("notice.found.one"), t("notice.found.text"))
        add("found, many", t("notice.found.many"), t("notice.found.text"))
        for key in ["noted", "exported"] { add("problem, \(key)", words.string("problem.noted"), t("notice.problem.\(key)")) }
        for (head, line) in [
            ("imported", "joined"), ("imported", "nothing"), ("exported", "open"), ("failed", "why"), ("notUndone", "why"),
        ] { add("other Mac, \(head)", t("notice.mac.\(head)"), t("notice.mac.\(line)")) }
        let done = t("notice.statement.done")
        add("statement, new", done, words.format("history.note.new", "1,240"))
        for key in ["newOne", "noTrades"] { add("statement, \(key)", done, words.string("history.note.\(key)")) }
        for key in ["nothingNewOne", "nothingNew"] {
            add("statement, \(key)", done, KeelStore.firstSentence(of: words.format("history.note.\(key)", "1,240")))
        }
        add("statement, failed", t("notice.statement.failed"), KeelStore.firstSentence(of: words.string("history.failed")))
        add("preview", t("notice.tip.title"), t("notice.tip.text"))
        add("new version", words.slotted("about.notice.title", ["v": "10.10.10"]))
        // The tag beside the account.
        keys.insert("notice.view")
        keys.formUnion([
            // The store puts these into its own.
            "changed", "cancelled", "expired", "rejected", "notArrived", "unconfirmed", "notAgain", "noStop", "changeRefused", "cancelRefused",
            "endedUnseen", "notWrittenDown", "message",
        ].map { "notice.order.\($0)" })
    }

    // MARK: - Orders

    private func orders() throws {
        let share = Self.stock, option = store.tradingPhrases.contractLabel(try Self.option())
        for name in [share, option] {
            for key in ["bought", "sold"] {
                add("filled, \(key)", f("notice.order.\(key)", "1,200", name), f("notice.order.inFull", "1,240.50"), shorter: "")
                add("filled, last", f("notice.order.\(key)", "1,200", name), f("notice.order.inFullLast", "100", "1,240.50"), shorter: "")
                add("filled, at", f("notice.order.\(key)", "1,200", name), f("notice.order.at", "1,240.50"), shorter: "")
                add("filled in part", f("notice.order.\(key)Part", "1,100", "1,200", name), f("notice.order.restWorks", "1,240.50"), shorter: "")
                add("filled in part, last", f("notice.order.\(key)Part", "1,100", "1,200", name), f("notice.order.last", "100", "1,240.50"), shorter: "")
            }
            add("sent without stop", f("notice.order.sent", sentence(try Contract.stock(share)).0), t("notice.order.noStopYet"))
        }
        let combination = parts(try Self.combination()).0
        add("combination filled", f("notice.order.filled", combination), f("notice.order.at", "12.45"))
        add("combination filled in part", f("notice.order.filledPart", "10", "100", combination), t("notice.order.restOnly"))
        add("cancel asked", t("notice.order.cancelAsked"), t("notice.order.mayFill"))
        for draft in try Self.drafts() {
            let what = parts(draft).0
            add("waits, \(draft.orderType)", t("notice.order.waits"), what, shorter: draft.contract.symbol, act: words.string("review.sent.changePrice"))
        }
    }

    private func sentence(_ contract: Contract) -> (String, String) {
        parts(OrderDraft.fresh(contract: contract, menuType: .limit, quote: Quote(symbol: contract.symbol, last: 1_240.5, bid: 1_240.4, ask: 1_240.6)))
    }

    private func parts(_ draft: OrderDraft) -> (String, String) {
        store.parts(ofSentence: store.tradingPhrases.sentence(
            for: draft, quantity: 1_200, schedule: draft.contract.sessionSchedule(), now: store.clock.now
        ))
    }

    private func tellOfOrder(_ news: OrderNotice.News, _ draft: OrderDraft, detail: String = "", brokerWords: String? = nil, withoutStop: Bool = false, _ origin: Origin = .keel) {
        var notice = OrderNotice(news, draft, detail: detail, orderQuantity: 1_200, brokerWords: brokerWords)
        if news == .stopsCoverPart { (notice.stopsCover, notice.positionSize) = (500, 1_200) }
        if withoutStop { notice.stopsGone = [draft] }
        let english = TradingPhrases(localizer: .english, now: store.clock.now), before = store.toldNotices.last?.id
        number += 1
        store.tellOfEntry(
            NotificationItem(
                id: "every-entry-\(number)", timestamp: store.clock.now, kind: news == .rejected ? .reject : .order, symbol: draft.contract.symbol,
                title: english.title(of: notice), body: english.body(of: notice, at: store.clock.now), needsAction: news != .placed, order: notice
            ),
            orderId: "every-\(number)", isKept: true
        )
        take("order \(withoutStop ? "without stop, " : "")\(news.rawValue), \(draft.menuEntryId?.rawValue ?? "combination")", origin, since: before)
    }

    // MARK: - Entries of the Bell

    private func entries() throws {
        let drafts = try Self.drafts()
        for draft in drafts {
            for news in OrderNotice.News.allCases where ![.message].contains(news) { tellOfOrder(news, draft) }
            for news in [OrderNotice.News.cancelled, .expired, .rejected, .notArrived] { tellOfOrder(news, draft, withoutStop: true) }
            tellOfOrder(.message, draft, brokerWords: Self.ibkrWords[0])
        }
        for said in Self.ibkrWords { tellOfOrder(.rejected, drafts[0], brokerWords: said, .ibkr) }

        for kind in AlertKindId.allCases {
            let rule = try Self.alert(kind, in: store)
            entry("alert \(kind.rawValue)", .priceAlert, rule.summaryText, "1,240.50 at 12:52 PM ET. Now off.", symbol: Self.stock)
        }
        entry("alerts more", .priceAlert, "28 more alerts triggered", "GOOGL rises above 1,240.50, NVDA rises above 190.00")
        entry("alerts without a line", .system, "Alerts not watched: no market data line", "Not watched: GOOGL rises above 1,240.50. Show fewer charts or free a line in Settings \u{203A} Data Budget.")
        let english = Localizer.english
        for key in ["filesDamaged", "historyDamaged", "filesNewer", "filesUnreadable"] {
            entry("files, \(key)", .system, english.string("notifications.text.files"), english.slotted("notifications.text.\(key)", ["files": "notifications.json"]))
        }
        entry("margin", .system, english.string("notifications.text.belowZero"), english.slotted("notifications.text.belowZeroBody", ["v": "-1,240,500.00"]))
        for key in ["full", "other"] { entry("log, \(key)", .system, words.string("log.stopped"), words.string("log.stopped.\(key)")) }
        entry("bulletin", .system, english.string("notifications.text.bulletin"), Self.ibkrWords[1], .ibkr)
        for key in ["exerciseRefused", "lapseRefused"] {
            entry(key, .reject, english.slotted("notifications.text.\(key)", ["sym": Self.stock]), Self.ibkrWords[0], .ibkr)
        }

        let label = try Self.option().displayLabel
        entry("risk, pin", .optionRisk, "\(label) has pin risk near 1002.5", "Underlying 1,002.40 is 0.1% from the 1002.5 strike with expiration today: after-hours moves can flip exercise or assignment.", needsAction: true)
        entry("risk, assignment", .optionRisk, "\(label) may be assigned", "Short 1,200 \u{00B7} 12.5% out of the money \u{00B7} delta -0.45", needsAction: true)
        for end in ["exercise", "roll"] {
            entry("risk, expiry", .optionRisk, "\(label) expires within 7 days", "Expiry Dec 18, 2026. Close the position, \(end) or let it expire.", needsAction: true)
        }
        entry("risk, share", .optionRisk, "\(label) is 28% of net liquidation", "Above a quarter of the account. A 10% move is $124,050.", needsAction: true)
    }

    private func entry(
        _ place: String, _ kind: NotificationKind, _ title: String, _ body: String, symbol: String? = nil, needsAction: Bool = false, _ origin: Origin = .keel
    ) {
        let before = store.toldNotices.last?.id
        number += 1
        store.tellOfEntry(
            NotificationItem(
                id: "every-entry-\(number)", timestamp: store.clock.now, kind: kind, symbol: symbol, title: title, body: body, needsAction: needsAction,
                brokerWrote: origin == .ibkr ? .body : nil
            ),
            orderId: nil, isKept: true
        )
        take(place, origin, since: before)
    }

    /// What IBKR really wrote to a refused order, and a bulletin.
    static let ibkrWords = [
        "YOUR ORDER IS NOT ACCEPTED. IN ORDER TO OBTAIN THE DESIRED POSITION YOUR EQUITY WITH LOAN VALUE MUST EXCEED THE INITIAL MARGIN",
        "The exchange has a technical problem and accepts no orders at the moment",
    ]

    static func alert(_ kind: AlertKindId, in store: KeelStore) throws -> AlertRule {
        let catalog = AlertKindCatalog.shared
        let holding = store.effectivePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind != .option }
        let held = store.effectivePositions.first { $0.contract.kind == .option }
        let context: AlertSubjectContext
        switch (catalog.spec(for: kind).group, holding, held) {
        case (.account, _, _): context = AlertSubjectContext(subject: .account, account: store.liveAccount)
        case (.option, _, let position?):
            context = AlertSubjectContext(
                subject: .option(contract: position.contract, position: position),
                quote: store.equityOrIndexContract(forSymbol: position.contract.symbol).flatMap { store.quote(for: $0) },
                optionQuote: Quote(symbol: position.contract.symbol, last: 9.12, bid: 9.05, ask: 9.2), position: position
            )
        case (.myPosition, let position?, _):
            context = AlertSubjectContext(subject: .stockPosition(position), quote: store.quote(for: position.contract), position: position, workingStopPrice: 172)
        case (_, let position?, _):
            context = AlertSubjectContext(subject: .symbol(position.contract), quote: store.quote(for: position.contract), position: position)
        default: throw BrokerError.unknownSymbol("NVDA")
        }
        let parameters = catalog.defaultParameters(for: kind, context: context)
        return try AlertRule(
            id: "every-\(kind.rawValue)", subject: context.subject, condition: AlertCondition(kind: kind, parameters: parameters),
            summaryText: catalog.summaryText(for: kind, parameters: parameters, context: context), repeatRule: .onlyOnce, hours: .preMarketToAfterHours,
            createdAt: store.clock.now, chartLevelPrice: catalog.chartLevelPrice(for: kind, parameters: parameters, context: context)
        )
    }

    // MARK: - Notes

    private func note(_ place: String, _ area: UndoArea, _ text: String, detail: String? = nil, _ kind: InlineNoteKind = .warning, _ origin: Origin = .keel) async {
        let before = store.toldNotices.last?.id
        await store.undoStack.postNote(in: area, text: text, detail: detail, kind: kind)
        await store.refreshTradingNotes()
        take(place, origin, since: before)
    }

    private func undoable(_ place: String, _ area: UndoArea, label: String, _ text: String, _ origin: Origin = .keel) async {
        let before = store.toldNotices.last?.id
        await store.undoStack.recordSync(label: label, area: area, noteText: text, undo: {})
        await store.refreshTradingNotes()
        take(place, origin, since: before)
    }

    private func notes() async throws {
        let option = store.tradingPhrases.contractLabel(try Self.option()), w = words
        let orders = KeelStore.orderNotes, drafts = KeelStore.draftNotes
        await note("alertwin.notSaved", .alerts, w.string("alertwin.notSaved"), .error)
        for kind in AlertKindId.allCases {
            let sentence = try Self.alert(kind, in: store).summaryText
            await undoable("alert added, \(kind.rawValue)", .alerts, label: "Add Alert", "Alert added: \(sentence).")
            await undoable("alert changed, \(kind.rawValue)", .alerts, label: "Change Alert", "Alert changed: \(sentence).")
        }
        let list = "Semiconductors and AI"
        await undoable("list, added", .lists, label: "Add Symbol", "Added \(Self.stock) to \(list).", .person)
        await note("list, scanner", .lists, "IB\u{2019}s scanner ranks Top % Gainers: its order cannot be changed.")
        for reason in ["Held is filled from your positions.", "With Alerts is filled from your alerts."] {
            await note("list, fixed", .lists, "\(reason) Its symbols cannot be removed.")
        }

        await note("draft kept", drafts, w.format("ticket.draft.kept", option), detail: w.string("ticket.draft.keptText"), .info)
        await note("draft changed", drafts, w.string("review.stale.draft"), .info)
        await note("price typed", .orders, "Type a price, or bid, ask, last or a percentage such as +1%.")
        await note("order ended", orders, w.string("review.stale.order"))
        await note("change not back", orders, w.string("ticket.change.notBack"))
        await note("position changed", orders, w.format("review.stale.position", option))
        await note("less than one share", .orders, w.format("review.fact.lessThanOneShare", "0.4567", Self.stock))
        await note("closing.note.goesOn", orders, w.format("closing.note.goesOn", parts(try Self.drafts()[2]).0), .info)
        for key in ["refused", "lapseRefused"] { await note("exercise.note.\(key)", orders, w.format("exercise.note.\(key)", "1,200 \(option)")) }
        for key in ["errorExerciseShort", "errorExerciseHeld"] { await note("review.fact.\(key)", orders, w.format("review.fact.\(key)", "1,200", option)) }

        let name = store.tradingPhrases.titleWithSize(of: try Self.drafts()[2], quantity: 1_200)
        await note("cancel, refused", orders, w.format("cancel.note.refused", name) + " " + w.string("cancel.fact.stillWorking"))
        for key in ["filled", "ended", "unknownOne"] { await note("cancel, \(key)", orders, w.format("cancel.note.\(key)", name), key == "unknownOne" ? .warning : .info) }
        await note("cancel, unknownMany", orders, w.format("cancel.note.unknownMany", "28"))
        await note("cancel all, one", orders, w.format("cancel.note.allOne", "28", name))
        await note("cancel all, many", orders, w.format("cancel.note.allMany", "27", "28"))
        await note("cancel all, done", orders, w.string("cancel.note.allDoneOne"), .info)
        await note("cancel all, done", orders, w.format("cancel.note.allDone", "28") + " " + w.format("cancel.note.allFilled", "12") + " " + w.format("became.all.partMany", "12"), .info)
        await note("cancel all, part", orders, w.format("cancel.note.allDone", "28") + " " + w.format("became.all.part", "100", "1,200", name), .info)
        await note("cancel all, none", orders, w.format("became.all.none", "28"), .info)
        await note("cancel all, none", orders, w.string("became.all.noneOne"), .info)
        for key in ["positionChanged", "limitMissing"] { await note("close.fact.\(key)", orders, w.string("close.fact.\(key)")) }
        await note("close.fact.stoppedInPart", orders, w.format("close.fact.stoppedInPart", "100", "1,200", name))
        for key in ["closeStopped", "closeStoppedFilled"] { await note("review.fact.\(key)", orders, w.format("review.fact.\(key)", name)) }
        for key in ["notConnected", "readOnly", "orderNotArrived", "changeNotArrived", "endedBeforeChange", "noAnswer", "notAccepted"] {
            await note("review.fact.\(key)", orders, w.string("review.fact.\(key)"))
        }
        await note("review.fact.closeStoppedBecause", orders, w.format("review.fact.closeStoppedBecause", name, Self.ibkrWords[0]), .warning, .ibkr)
    }
}
