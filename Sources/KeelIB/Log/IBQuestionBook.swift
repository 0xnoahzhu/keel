import Foundation
import KeelDomain
import KeelWire

/// One question to IBKR, from the place that asked to its answer. It has one number in every line about it.
struct IBQuestion {
    typealias ID = Int

    enum Key: Hashable {
        case request(Int32)
        case order(Int32)
        /// A message without a number: IB can hold only one such question at a time.
        case named(String)
    }

    let id: ID
    let key: Key
    let name: String
    let place: String
    let subject: LogFields
    /// A line that goes on after its first message.
    let isStream: Bool
    /// Asked again and again: it has lines only when it is slow or goes wrong.
    let isQuiet: Bool
    /// A one-time quote (`A118`): only its round has a line.
    let isOnce: Bool
    let askedAt: Date
    var sentAt: Date?
    var parts = 0
    /// When it was last named as open.
    var namedAt: Date?

    var isCancel: Bool { name == "cancelOrder" }
    /// It goes on and its first message may take hours. An order is waited for.
    var isLine: Bool { if case .request = key { isStream } else { false } }
}

/// The one-time quotes since the last line about them. An open chain asks for dozens every few seconds, around the clock.
struct IBOneTimeQuotes {
    /// A round that has not ended after this is told as far as it is.
    static let longest: TimeInterval = 60

    private var numbers: Set<Int32> = []
    private var oldNumbers: Set<Int32> = []
    private var open: Set<IBQuestion.ID> = []
    private var begin: Date?
    private var counts: [String: Int] = [:]
    private var (first, last): (LogFields, LogFields) = ([:], [:])

    /// Whether a number of a request is that of a one-time quote.
    func contains(_ number: Int32) -> Bool { numbers.contains(number) || oldNumbers.contains(number) }

    mutating func asked(_ question: IBQuestion) {
        if case .request(let number) = question.key {
            if numbers.count >= 5_000 { (oldNumbers, numbers) = (numbers, []) }
            numbers.insert(number)
        }
        if begin == nil { (begin, first) = (question.askedAt, question.subject) }
        last = question.subject
        open.insert(question.id)
        counts["asked", default: 0] += 1
    }

    mutating func ended(_ question: IBQuestion, _ event: String) {
        open.remove(question.id)
        counts[event, default: 0] += 1
    }

    /// The number is one of another request from now on.
    mutating func forget(_ number: Int32) {
        numbers.remove(number)
        oldNumbers.remove(number)
    }

    mutating func tell(now: Date, isLast: Bool = false, log: KeelLog) {
        guard let begin, open.isEmpty || isLast || now.timeIntervalSince(begin) >= Self.longest else { return }
        log.write(.question, "one-time-quotes", [
            "asked": counts["asked"], "answered": counts["answered"], "refused": counts["refused"], "without-answer": counts["given-up"],
            "dropped": counts["dropped"], "stillOpen": open.isEmpty ? nil : open.count, "took": max(0, now.timeIntervalSince(begin)),
            "first": LogValue.fields(first), "last": LogValue.fields(last)
        ])
        (self.begin, counts) = (nil, [:])
    }
}

/// The questions that are open, and those that were given up, whose answers may still come.
struct IBQuestionBook {
    /// What has been open for longer is named again and again.
    static let slowSeconds: TimeInterval = 10
    /// A line on which nothing happens, an option at night for example, can wait for its first message until the morning. After a minute
    /// it is named only this often: every ten seconds a hundred of them would fill the file of a day by themselves.
    static let quietLineSeconds: TimeInterval = 600

    private var questions: [IBQuestion.ID: IBQuestion] = [:]
    private var byKey: [IBQuestion.Key: [IBQuestion.ID]] = [:]
    /// Questions without an answer in time, by what an answer would name.
    private var givenUp: [IBQuestion.Key: IBQuestion] = [:]
    /// What a number stands for, for as long as something about it can come.
    private var subjects: [Int32: LogFields] = [:]
    private var oldSubjects: [Int32: LogFields] = [:]
    private(set) var once = IBOneTimeQuotes()

    subscript(id: IBQuestion.ID) -> IBQuestion? { questions[id] }

    var allOpen: [IBQuestion.ID] { questions.keys.sorted() }

    func open(_ key: IBQuestion.Key) -> IBQuestion.ID? { byKey[key]?.first }

    func subject(of number: Int32) -> LogFields { subjects[number] ?? oldSubjects[number] ?? [:] }

    // MARK: - The way of a question

    mutating func ask(_ request: IBRequest, by place: String, connection: Int, now: Date, log: KeelLog) -> IBQuestion.ID? {
        let subject = Self.subject(of: request)
        if let number = Self.number(of: request) { remember(subject, for: number) }
        if let ended = Self.ends(request), let id = open(.request(ended)) {
            end(id, "given-up", why: "nobody wants it any more", now: now, log: log)
        }
        guard let key = Self.key(of: request) else { return nil }
        let name = LogFields.naming(request).name
        let question = IBQuestion(
            id: log.nextNumber(), key: key, name: name, place: String(place.prefix { $0 != "(" }), subject: subject,
            isStream: Self.isStream(request) && !Self.isOnce(request), isQuiet: Self.isRepeated(request) || Self.isOnce(request),
            isOnce: Self.isOnce(request), askedAt: now
        )
        questions[question.id] = question
        byKey[key, default: []].append(question.id)
        givenUp[key] = nil
        if question.isOnce { once.asked(question) } else if case .request(let number) = key { once.forget(number) }
        if !question.isQuiet { log.write(.question, "asked", line(question).with(["connection": connection])) }
        return question.id
    }

    mutating func sent(_ id: IBQuestion.ID, now: Date, log: KeelLog) {
        guard let question = questions[id] else { return }
        questions[id]?.sentAt = now
        if !question.isQuiet {
            log.write(.question, "sent", ["question": id, "waited": max(0, now.timeIntervalSince(question.askedAt))])
        }
    }

    /// - Parameter isWorking: of a message about an order: the order goes on, so this is no answer to its cancellation. The list of the
    ///   open orders says that every few seconds.
    mutating func answered(_ key: IBQuestion.Key, isPart: Bool, isWorking: Bool = false, now: Date, log: KeelLog) {
        guard let id = byKey[key]?.first(where: { questions[$0].map { $0.sentAt != nil && !($0.isCancel && isWorking) } ?? false }) else {
            guard !isWorking || givenUp[key]?.isCancel != true else { return }
            guard !isPart, let late = givenUp.removeValue(forKey: key), !late.isOnce else { return }
            log.write(.question, "too-late", line(late).with(["took": now.timeIntervalSince(late.askedAt)]))
            return
        }
        questions[id]?.parts += 1
        if !isPart { end(id, "answered", why: nil, now: now, log: log) }
    }

    /// Ends a question once; after that the call does nothing.
    mutating func end(_ id: IBQuestion.ID, _ event: String, why: String?, now: Date, log: KeelLog) {
        guard let question = questions.removeValue(forKey: id) else { return }
        byKey[question.key]?.removeAll { $0 == id }
        if byKey[question.key]?.isEmpty == true { byKey[question.key] = nil }
        if event == "given-up", question.sentAt != nil {
            if givenUp.count > 1_000 { givenUp = [:] }
            givenUp[question.key] = question
        }
        if question.isOnce { return once.ended(question, event) }
        guard !question.isQuiet || question.namedAt != nil || event != "answered" else { return }
        log.write(.question, event, line(question).with([
            "why": why, "took": max(0, now.timeIntervalSince(question.askedAt)), "parts": question.parts > 1 ? question.parts : nil
        ]))
    }

    /// Names everything that has waited for more than ten seconds.
    mutating func nameSlow(now: Date, log: KeelLog) {
        tellOneTimeQuotes(now: now, log: log)
        let slow = questions.values.filter { question in
            let age = now.timeIntervalSince(question.askedAt)
            // The Gateway itself takes eleven seconds to end a one-time quote.
            guard age >= Self.slowSeconds * (question.isOnce ? 3 : 1) else { return false }
            guard question.isLine, question.sentAt != nil, age > 60, let namedAt = question.namedAt else { return true }
            return now.timeIntervalSince(namedAt) >= Self.quietLineSeconds
        }.sorted { $0.id < $1.id }
        guard !slow.isEmpty else { return }
        for question in slow { questions[question.id]?.namedAt = now }
        log.write(.question, "open", [
            "count": slow.count,
            "questions": slow.prefix(20).map { question in
                line(question).with(["since": now.timeIntervalSince(question.askedAt), "state": question.sentAt == nil ? "waits for its turn" : "sent"])
            }
        ])
    }

    /// - Parameter isLast: nobody calls again, the connection is gone.
    mutating func tellOneTimeQuotes(now: Date, isLast: Bool = false, log: KeelLog) { once.tell(now: now, isLast: isLast, log: log) }

    private func line(_ question: IBQuestion) -> LogFields {
        let number: LogFields = switch question.key {
        case .request(let number): ["request": number]
        case .order(let number): ["orderId": number]
        case .named: [:]
        }
        return (["question": question.id, "message": question.name, "for": question.place] as LogFields).with(number).with(question.subject)
    }

    /// Two halves: when one is full, the older one goes.
    private mutating func remember(_ subject: LogFields, for number: Int32) {
        guard !subject.isEmpty else { return }
        if subjects.count >= 10_000 { (oldSubjects, subjects) = (subjects, [:]) }
        subjects[number] = subject
    }

    // MARK: - What the messages are

    static func isAboutAnOrder(_ request: IBRequest) -> Bool {
        switch request {
        case .placeOrder, .cancelOrder, .reqGlobalCancel, .exerciseOptions: true
        default: false
        }
    }

    /// The list of the open orders every few seconds and the heartbeat.
    static func isRepeated(_ request: IBRequest) -> Bool {
        switch request {
        case .reqAllOpenOrders, .reqCurrentTime, .reqCurrentTimeInMillis: true
        default: false
        }
    }

    static func isOnce(_ request: IBRequest) -> Bool {
        if case .reqMktData(let ask) = request { ask.snapshot } else { false }
    }

    private static func isStream(_ request: IBRequest) -> Bool {
        switch request {
        case .reqMktData, .reqMktDepth, .reqTickByTickData, .reqPnL, .reqPnLSingle, .reqAcctData, .reqPositions, .reqAccountSummary,
             .reqPositionsMulti, .reqAccountUpdatesMulti, .reqRealTimeBars, .placeOrder, .cancelOrder: true
        case .reqHistoricalData(let ask): ask.keepUpToDate
        default: false
        }
    }

    /// The number a message carries, of a request or of an order.
    private static func number(of request: IBRequest) -> Int32? {
        guard let payload = Mirror(reflecting: request).children.first?.value else { return nil }
        for child in Mirror(reflecting: payload).children where child.label == "reqId" || child.label == "orderId" { return child.value as? Int32 }
        return nil
    }

    private static func ends(_ request: IBRequest) -> Int32? {
        switch request {
        case .cancelContractData, .cancelMktData, .cancelMktDepth, .cancelTickByTickData, .cancelHistoricalData, .cancelRealTimeBars,
             .cancelHeadTimestamp, .cancelHistogramData, .cancelHistoricalTicks, .cancelScannerSubscription, .cancelPositionsMulti,
             .cancelAccountSummary, .cancelAccountUpdatesMulti, .cancelPnL, .cancelPnLSingle, .cancelCalculateImpliedVolatility,
             .cancelCalculateOptionPrice: number(of: request)
        default: nil
        }
    }

    /// `nil` for what IB does not answer.
    static func key(of request: IBRequest) -> IBQuestion.Key? {
        switch request {
        case .placeOrder(let place): .order(place.orderId)
        case .cancelOrder(let cancel): .order(cancel.orderId)
        case .reqOpenOrders, .reqAllOpenOrders: .named("openOrders")
        case .reqCompletedOrders: .named("completedOrders")
        case .reqPositions: .named("positions")
        case .reqAcctData(let data): data.subscribe ? .named("account") : nil
        case .reqCurrentTime, .reqCurrentTimeInMillis: .named("currentTime")
        case .reqManagedAccts: .named("managedAccounts")
        case .reqIds: .named("nextValidId")
        case .reqMarketRule(let rule): .named("marketRule \(rule.marketRuleId)")
        case .reqNewsProviders: .named("newsProviders")
        case .reqMktDepthExchanges: .named("marketDepthExchanges")
        case .reqScannerParameters: .named("scannerParameters")
        case .reqFamilyCodes: .named("familyCodes")
        case .startApi, .setServerLogLevel, .reqMarketDataType, .reqNewsBulletins, .cancelNewsBulletins, .reqAutoOpenOrders,
             .reqGlobalCancel, .cancelPositions, .exerciseOptions: nil
        default: ends(request) == nil ? number(of: request).map(IBQuestion.Key.request) : nil
        }
    }

    /// Which question an event answers, and whether more of the answer follows.
    static func key(answeredBy event: IBEvent) -> (IBQuestion.Key, isPart: Bool)? {
        switch event {
        case .tickPrice(let tick): (.request(tick.reqId), false)
        case .tickSize(let tick): (.request(tick.reqId), false)
        case .tickGeneric(let tick): (.request(tick.reqId), false)
        case .tickString(let tick): (.request(tick.reqId), false)
        case .tickOptionComputation(let tick): (.request(tick.reqId), false)
        case .marketDepth(let row): (.request(row.reqId), false)
        case .tickByTick(let tick): (.request(tick.reqId), false)
        case .pnl(let pnl): (.request(pnl.reqId), false)
        case .pnlSingle(let pnl): (.request(pnl.reqId), false)
        case .historicalDataUpdate: nil
        // Older Gateways say the end in the same message.
        case .historicalData(let data): (.request(data.reqId), data.legacyEndDateStr == nil)
        case .historicalDataEnd(let end): (.request(end.reqId), false)
        case .contractData(let data): (.request(data.reqId), true)
        case .contractDataEnd(let end): (.request(end.reqId), false)
        case .secDefOptParameter(let data): (.request(data.reqId), true)
        case .secDefOptParameterEnd(let end): (.request(end.reqId), false)
        case .historicalNews(let news): (.request(news.reqId), true)
        case .historicalNewsEnd(let end): (.request(end.reqId), false)
        case .executionDetails(let fill): (.request(fill.reqId), true)
        case .executionDetailsEnd(let end): (.request(end.reqId), false)
        case .accountSummary(let row): (.request(row.reqId), true)
        case .accountSummaryEnd(let end): (.request(end.reqId), false)
        case .positionMulti(let position): (.request(position.reqId), true)
        case .accountUpdateMulti(let value): (.request(value.reqId), true)
        case .orderStatus(let status): (.order(status.orderId), false)
        case .openOrder(let open): (.order(open.orderId), false)
        case .openOrdersEnd: (.named("openOrders"), false)
        case .completedOrdersEnd: (.named("completedOrders"), false)
        case .positionEnd: (.named("positions"), false)
        case .accountDataEnd: (.named("account"), false)
        case .currentTime, .currentTimeInMillis: (.named("currentTime"), false)
        case .managedAccounts: (.named("managedAccounts"), false)
        case .nextValidId: (.named("nextValidId"), false)
        case .marketRule(let rule): (.named("marketRule \(rule.marketRuleId)"), false)
        case .newsProviders: (.named("newsProviders"), false)
        case .marketDepthExchanges: (.named("marketDepthExchanges"), false)
        case .scannerParameters: (.named("scannerParameters"), false)
        case .familyCodes: (.named("familyCodes"), false)
        case .errorMessage, .completedOrder, .commissionAndFeesReport, .newsBulletin, .accountValue, .portfolioValue, .accountUpdateTime,
             .position, .marketDataType, .tickReqParams, .tickNews, .orderBound, .rerouteRequest: nil
        default: number(of: event).map { (.request($0), false) }
        }
    }

    private static func number(of event: IBEvent) -> Int32? {
        guard let payload = Mirror(reflecting: event).children.first?.value else { return nil }
        for child in Mirror(reflecting: payload).children where child.label == "reqId" { return child.value as? Int32 }
        return nil
    }

    /// What a request is about: the symbol, the contract, the candles, the order.
    private static func subject(of request: IBRequest) -> LogFields {
        guard let payload = Mirror(reflecting: request).children.first?.value else { return [:] }
        for child in Mirror(reflecting: payload).children where child.label == "contract" {
            guard let contract = child.value as? IBWireContract else { break }
            var fields = IBLogbook.fields(of: contract)
            if case .reqHistoricalData(let ask) = request {
                fields = fields.with(["what": ask.whatToShow, "size": ask.barSizeSetting, "span": ask.duration, "until": ask.endDateTime])
            }
            return fields
        }
        return [:]
    }
}
