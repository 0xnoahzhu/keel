import Foundation
import KeelDomain
import KeelWire

/// What Keel has to know of its last messages to live with IB's limits (`A82`).
struct IBLimitsBook {
    /// Set around a question that is asked a second time: there is no third.
    @TaskLocal static var asksAgain = false

    /// An error `100` may be about a message of the last two seconds.
    static let doubtSeconds: TimeInterval = 2
    /// So long the answers of those that were heard may still take, before the others are asked again.
    static let patienceSeconds: TimeInterval = 1

    struct Question {
        let request: IBRequest
        let key: IBQuestion.Key?
        let attention: BrokerAttention?
        let isRepeat: Bool
        let leftAt: Date

        var number: Int32? { if case .request(let number) = key { number } else { nil } }
        /// The line it ends.
        var ended: Int32? { IBClient.marketLineEnded(by: request) }
    }

    private(set) var unanswered: [Question] = []
    /// The first and the last error `100` without a number since questions were asked again last.
    private var refused: (first: Date, last: Date)?
    /// Those the Gateway named in an error `100`.
    private var named: Set<Int32> = []
    /// Asked again under their old number. Was the first one heard after all, IB answers the second one with 322.
    private var secondTime: Set<Int32> = []
    /// Lines whose end was said a second time. Was it heard the first time, IB knows no such line any more.
    private var endedTwice: Set<Int32> = []
    /// Questions for history that the Gateway has and has not finished, and whether each of them runs on after its first answer.
    private var openHistory: [Int32: Bool] = [:]
    /// Questions for the details of a contract and scans that have left and are not ended.
    private(set) var openQuestions: Set<Int32> = []
    /// The turn of a question with a waiter of its own is waited for in one of these.
    var sending: [Int32: Task<Void, Never>] = [:]
    var again: Task<Void, Never>?
    /// The hours of the past days, by what they are the hours of (`sharedSchedule`).
    var schedules: [String: Task<IBHistoricalScheduleEvent, any Error>] = [:]

    mutating func leaves(_ request: IBRequest, attention: BrokerAttention?, isRepeat: Bool, isHeard: Bool, now: Date) {
        switch request {
        case .reqHistoricalData(let ask): openHistory[ask.reqId] = ask.keepUpToDate
        case .reqContractData(let ask): openQuestions.insert(ask.reqId)
        case .cancelContractData(let cancel): openQuestions.remove(cancel.reqId)
        case .reqScannerSubscription(let ask): openQuestions.insert(ask.reqId)
        case .cancelScannerSubscription(let cancel): openQuestions.remove(cancel.reqId)
        // While IB's servers are away nobody may hear it: it is said again when they are back.
        case .cancelHistoricalData(let cancel) where isHeard: openHistory[cancel.reqId] = nil
        default: break
        }
        if refused == nil, named.isEmpty { unanswered.removeAll { now.timeIntervalSince($0.leftAt) > Self.doubtSeconds } }
        guard Self.mayBeAskedAgain(request) else { return }
        unanswered.append(Question(
            request: request, key: IBQuestionBook.key(of: request), attention: attention, isRepeat: isRepeat, leftAt: now
        ))
    }

    func isOpenHistory(_ number: Int32) -> Bool { openHistory[number] != nil }

    /// Only what reads, and only what asks. What places, changes, cancels or exercises is never repeated (`A72`); a preview is not either.
    static func mayBeAskedAgain(_ request: IBRequest) -> Bool {
        guard request.effect == .reads else { return false }
        switch request {
        case .startApi, .reqCurrentTime, .reqCurrentTimeInMillis, .reqIds, .cancelNewsBulletins, .cancelPositions: return false
        case .reqAcctData(let data): return data.subscribe
        case .reqMarketDataType, .reqNewsBulletins: return true
        // Nobody answers the end of a market data line: was it turned away, the line would stay open for good.
        case .cancelMktData, .cancelMktDepth, .cancelTickByTickData, .cancelHistoricalData: return true
        // Everything else that ends something has no key.
        default: return IBQuestionBook.key(of: request) != nil
        }
    }

    /// Returns the number of a question for history that has ended, and whether with an answer.
    mutating func heard(_ event: IBEvent) -> (request: Int32, isAnswered: Bool)? {
        if !unanswered.isEmpty { noteAnswer(event) }
        switch event {
        case .contractDataEnd(let end):
            openQuestions.remove(end.reqId)
            return nil
        case .historicalDataEnd(let end):
            if openHistory[end.reqId] == false { openHistory[end.reqId] = nil }
            return (end.reqId, true)
        case .historicalData(let data) where data.legacyEndDateStr != nil:
            if openHistory[data.reqId] == false { openHistory[data.reqId] = nil }
            return (data.reqId, true)
        case .historicalSchedule(let schedule):
            openHistory[schedule.reqId] = nil
            return (schedule.reqId, true)
        case .histogramData(let data): return (data.reqId, true)
        case .historicalNewsEnd(let end): return (end.reqId, true)
        case .errorMessage(let error) where error.id != IBWireSentinels.noValidId && !IBErrorClassifier.classify(error).isNonFailingNotice:
            let isForgiven = error.errorCode == 322 && secondTime.contains(error.id)
            if !isForgiven { openHistory[error.id] = nil }
            return isForgiven ? nil : (error.id, false)
        default: return nil
        }
    }

    private mutating func noteAnswer(_ event: IBEvent) {
        let key: IBQuestion.Key? = switch event {
        case .marketDataType(let type): .request(type.reqId)
        case .tickReqParams(let tick): .request(tick.reqId)
        case .errorMessage(let error): error.errorCode == 100 || error.id == IBWireSentinels.noValidId ? nil : .request(error.id)
        default: IBQuestionBook.key(answeredBy: event)?.0
        }
        guard let key, let place = unanswered.firstIndex(where: { $0.key == key }) else { return }
        // The Gateway reads in turn: what left before an answered question and was not turned away was heard, the ends of lines too.
        let isHeard = refused == nil && named.isEmpty
        unanswered = unanswered.enumerated().filter { $0.element.key != key && !(isHeard && $0.offset < place && $0.element.ended != nil) }.map(\.element)
    }

    /// Notes an error `100`. Returns whether something may be asked again because of it.
    mutating func tooMany(_ number: Int32, now: Date) -> Bool {
        if number == IBWireSentinels.noValidId {
            refused = (refused?.first ?? now, now)
            return true
        }
        guard isRepeatable(number) else { return false }
        named.insert(number)
        return true
    }

    /// Whether the question with this number is one that is asked again.
    func isRepeatable(_ number: Int32) -> Bool { unanswered.contains { ($0.number ?? $0.ended) == number && !$0.isRepeat } }

    /// What is asked again now, what is on show first. The kind of the prices goes before all of them.
    mutating func takeDoubtful() -> [Question] {
        defer { (refused, named, unanswered) = (nil, [], []) }
        let doubtful = unanswered.filter { question in
            guard !question.isRepeat else { return false }
            if let number = question.number ?? question.ended, named.contains(number) { return true }
            guard let refused else { return false }
            return question.leftAt >= refused.first.addingTimeInterval(-Self.doubtSeconds) && question.leftAt <= refused.last
        }
        func place(_ question: Question) -> Int {
            if case .reqMarketDataType = question.request { return -1 }
            // What gives a line back makes room for the others.
            if question.ended != nil { return -1 }
            return (question.attention?.rank ?? .inSight).rawValue
        }
        return doubtful.enumerated().sorted { (place($0.element), $0.offset) < (place($1.element), $1.offset) }.map(\.element)
    }

    mutating func asksASecondTime(_ number: Int32) { secondTime.insert(number) }

    func isEndedAgain(_ number: Int32) -> Bool { endedTwice.contains(number) }

    mutating func endsASecondTime(_ number: Int32) { endedTwice.insert(number) }

    func forgives(_ error: IBErrorMessageEvent) -> Bool {
        (error.errorCode == 322 && secondTime.contains(error.id)) || ([300, 310, 366].contains(error.errorCode) && endedTwice.contains(error.id))
    }

    /// The connection is gone.
    mutating func end() {
        again?.cancel()
        for task in sending.values { task.cancel() }
        for task in schedules.values { task.cancel() }
        self = IBLimitsBook()
    }
}

extension IBClient {
    /// The end of a question leaves only as long as that question is open: IB answers 366 otherwise.
    func isWorthSending(_ request: IBRequest) -> Bool {
        switch request {
        case .cancelHistoricalData(let cancel): limits.isEndedAgain(cancel.reqId) || limits.isOpenHistory(cancel.reqId)
        // Taken back before its turn had come, it was never asked (`A99`).
        case .cancelContractData(let cancel): limits.openQuestions.contains(cancel.reqId)
        case .cancelScannerSubscription(let cancel): limits.openQuestions.contains(cancel.reqId)
        default: true
        }
    }

    static func marketLineEnded(by request: IBRequest) -> Int32? {
        switch request {
        case .cancelMktData(let line): line.reqId
        case .cancelMktDepth(let line): line.reqId
        case .cancelTickByTickData(let line): line.reqId
        case .cancelHistoricalData(let line): line.reqId
        default: nil
        }
    }

    static func asksForCandles(_ request: IBRequest) -> Bool {
        if case .reqHistoricalData(let ask) = request { ask.whatToShow != "SCHEDULE" } else { false }
    }

    func noteForLimits(_ event: IBEvent) async {
        guard let ended = limits.heard(event) else { return }
        await pacing.historyEnded(ended.request, isAnswered: ended.isAnswered)
    }

    // MARK: - Too many messages (100)

    /// Whether an event is an error `100` about a question that Keel asks again by itself: nobody has to hear of it.
    func asksAgain(after event: IBEvent) -> Bool {
        if case .errorMessage(let error) = event, error.errorCode == 100 { limits.isRepeatable(error.id) } else { false }
    }

    /// The Gateway has refused a message and often does not say which. What reads and has no answer yet is asked again, once.
    func tooManyMessages(_ error: IBClassifiedError) async {
        if limits.tooMany(error.id, now: clock.now) {
            if limits.again == nil {
                let clock = self.clock
                limits.again = Task { [weak self] in
                    guard (try? await clock.sleep(seconds: IBLimitsBook.patienceSeconds)) != nil else { return }
                    await self?.askAgain()
                }
            }
        } else {
            failPendingRequestWaiters(forReqId: error.id, classified: error)
        }
        let rate = await pacing.currentMaxMessagesPerSecond
        let newRate = await pacing.noteMaxRateExceeded()
        let times = await pacing.refusalsInSession
        log.write(.question, "slower", [
            "before": rate, "after": newRate, "limit": "messages a second", "timesInSession": times, "forTheSession": times > 1
        ])
        if newRate < rate { emit(.messageRateHalved(newMaxPerSecond: newRate)) }
    }

    private func askAgain() {
        limits.again = nil
        let questions = limits.takeDoubtful()
        log.write(.question, "asked-again", [
            "count": questions.count, "why": "too many messages a second", "messages": questions.prefix(20).map { LogFields.naming($0.request).name }
        ])
        // Each waits for its turn by itself: one for history can wait for seconds.
        for question in questions {
            Task {
                await IBLimitsBook.$asksAgain.withValue(true) {
                    await BrokerAsker.$attention.withValue(question.attention) { await self.askAgain(question) }
                }
            }
        }
    }

    private func askAgain(_ question: IBLimitsBook.Question) async {
        await log.attempt("ask again after too many messages") {
            let allocate: () -> Int32 = { self.allocateRequestId() }
            switch question.request {
            // A line gets a new number, and the old one is ended first: the Gateway may have heard of it after all.
            case .reqMktData(let ask):
                guard let line = marketDataBudget.quoteEntry(forReqId: ask.reqId) else { break }
                return try await renewMarketData(target: line.target, endingOld: true)
            case .reqMktDepth(let ask):
                guard let line = marketDataBudget.depthEntry(forReqId: ask.reqId) else { return }
                return try await renewMarketDepth(target: line.target)
            case .reqTickByTickData(let ask):
                guard let line = marketDataBudget.tickByTickEntry(forReqId: ask.reqId),
                      let request = marketDataBudget.renewTickByTick(target: line.target, allocateReqId: allocate) else { return }
                return try await sendRenewed([.cancelTickByTickData(IBCancelTickByTickRequest(reqId: ask.reqId)), request])
            case .reqHistoricalData(let ask):
                guard let line = marketDataBudget.liveBarEntry(forReqId: ask.reqId) else { break }
                guard let request = marketDataBudget.renewLiveBars(streamKey: line.streamKey, allocateReqId: allocate) else { return }
                return try await sendRenewed([.cancelHistoricalData(IBCancelHistoricalDataRequest(reqId: ask.reqId)), request])
            default: break
            }
            if let ended = question.ended { limits.endsASecondTime(ended) }
            if let number = question.number {
                guard isStillAwaited(number) else { return }
                limits.asksASecondTime(number)
            }
            try await send(question.request)
        }
    }

    // MARK: - The same thing is asked once

    /// The hours of the past days, the regular ones or all of them: one question for a symbol and its options, and one for all stocks whose hours read alike in
    /// their contract details (hours are data of each contract, `design/docs/HOURS-SPEC.md`, so a stock whose hours read otherwise asks
    /// for its own). A stock that is traded only since a few weeks does not answer for the others.
    func sharedSchedule(
        of contract: IBWireContract, duration: String, useRTH: Bool = true, hours: [String?]?
    ) async throws -> IBHistoricalScheduleEvent {
        let kind = "\(SessionSchedule.usEquities.tradeDate(at: clock.now)) \(duration) \(useRTH ? "regular" : "all") \(contract.secType)"
        let own = "\(kind) \(contract.symbol)"
        if let known = limits.schedules[own] { return try await known.value }
        // Without hours there is nothing that reads alike.
        let alike = hours.flatMap { $0.contains { $0?.isEmpty == false } ? $0 : nil }
            .map { "\(kind) " + $0.map { $0 ?? "-" }.joined(separator: "|") }
        if let alike, let known = limits.schedules[alike], let event = try? await known.value, event.sessions.count >= Self.enoughSessions {
            limits.schedules[own] = known
            return event
        }
        if let known = limits.schedules[own] { return try await known.value }
        let question = Task { try await self.fetchHistoricalSchedule(contract: contract, duration: duration, useRTH: useRTH) }
        limits.schedules[own] = question
        if let alike { limits.schedules[alike] = question }
        do { return try await question.value } catch {
            for (name, task) in limits.schedules where task == question { limits.schedules[name] = nil }
            throw error
        }
    }

    /// Of 35 days about 24 are trade dates.
    private static let enoughSessions = 20

    // MARK: - Too much history (162)

    func historyWasTooMuch(_ request: Int32) async {
        guard await pacing.noteHistoricalPacingViolation(request: request) else { return }
        log.write(.question, "counts-all-history", [
            "request": request, "why": "IBKR refused larger candles for their pace", "limit": configuration.pacing.maxHistoryWeightPer10Min
        ])
    }

    /// For the line `traffic`: whether IBKR counts larger candles can be read from it.
    func historyFigures() async -> LogFields {
        let metrics = await pacing.metrics()
        return [
            "historyTowardLimit": metrics.historyWeightLast10Min, "largerHistory": metrics.largerHistoryLast10Min,
            "largerHistoryAnswered": metrics.largerHistoryAnsweredLast10Min, "countsAllHistory": await pacing.countsEveryHistory
        ]
    }
}

// MARK: - More ticks over an open line (`A92`)

extension IBClient {
    /// Asks for an open quote line again with these generic ticks and no others. Its readers stay. Nothing happens while it has no line.
    func setTicks(_ ticks: String, of target: IBSubscriptionTarget) async throws {
        guard state.isConnectedToGateway else { throw IBClientError.notConnected }
        let requests = marketDataBudget.setQuoteTicks(ticks, target: target, allocateReqId: { self.allocateRequestId() })
        guard !requests.isEmpty else { return }
        try await sendRenewed(requests)
    }
}
