import Foundation
import KeelDomain
import KeelWire

/// What an `IBClient` writes down: each message or its count, each question to IBKR from the place that asked to its answer, the lines,
/// the connection, and the messages themselves for the last minutes. It belongs to one client and is used only by it. When nobody hands
/// a log in, nothing of it runs.
///
/// `docs/dev/LOG.md` lists what is written in full and what is counted.
final class IBLogbook {
    let log: KeelLog
    let keeper: (any LastMinutesKeeper)?
    let cleaner: IBMessageCleaner

    /// The number of the connection in this run, and what went through it.
    private(set) var connection = 0
    private(set) var messagesIn = 0
    /// What the system called the end of the connection that is ending now.
    var systemError: String?
    private(set) var messagesOut = 0
    private(set) var skipped = 0
    private var serverVersion = 0
    private var schedule = SessionSchedule.usEquities

    var questions = IBQuestionBook()
    /// By the number of the account: a Gateway can send the values of several.
    private var rounds: [String: AccountRound] = [:]
    private var roundTime: String?
    private var trafficAt: (connection: Int, time: Date)?

    init(log: KeelLog, keeper: (any LastMinutesKeeper)?) {
        self.log = log
        self.keeper = log.isSilent ? nil : keeper
        cleaner = IBMessageCleaner(log: log)
    }

    var isSilent: Bool { log.isSilent }

    // MARK: - The connection

    func connecting(attempt: Int, clientId: Int32, versions: ClosedRange<IBServerVersion>) {
        guard !isSilent else { return }
        connection += 1
        (messagesIn, messagesOut, skipped, serverVersion) = (0, 0, 0, 0)
        log.write(.gateway, "connecting", [
            "connection": connection, "attempt": attempt, "clientId": clientId, "versions": "\(versions.lowerBound.rawValue)..\(versions.upperBound.rawValue)"
        ])
    }

    func handshakeLeaves(versions: ClosedRange<IBServerVersion>) {
        guard !isSilent else { return }
        messagesOut += 1
        let fields: LogFields = [
            "connection": connection, "versions": "\(versions.lowerBound.rawValue)..\(versions.upperBound.rawValue)"
        ]
        log.write(.out, "handshake", fields)
        keep(.out, .fields("handshake") { fields })
    }

    func bannerCame(_ banner: IBServerHandshakeBanner) {
        guard !isSilent else { return }
        serverVersion = banner.serverVersion.rawValue
        messagesIn += 1
        let fields: LogFields = [
            "connection": connection, "serverVersion": serverVersion, "connectionTime": banner.connectionTime
        ]
        log.write(.in, "handshake", fields)
        keep(.in, .fields("handshake") { fields })
    }

    func connected(_ snapshot: IBSessionSnapshot, state: IBClientSessionState, isReplay: Bool, took: TimeInterval) {
        let isWhole: Bool = if case .connected = state { true } else { false }
        log.write(.gateway, isWhole ? "connected" : "connected-without-ibkr", [
            "connection": connection, "serverVersion": snapshot.serverVersion.rawValue, "clientId": snapshot.clientId,
            "nextOrderId": snapshot.nextValidOrderId, "accounts": snapshot.managedAccounts, "accountsNeverCame": snapshot.usedManagedAccountsFallback,
            "readOnly": snapshot.isReadOnlyAPI, "asksAgain": isReplay, "took": took
        ])
    }

    func disconnected(_ reason: IBSessionDisconnectReason, traffic: IBFrameTraffic?, now: Date) {
        guard !isSilent else { return }
        endRound()
        endQuestions(why: "the connection is gone", now: now)
        writeTraffic(traffic)
        let isWanted = reason == .clientRequested
        log.write(.gateway, isWanted ? "closed" : "lost", [
            "connection": connection, "why": String(describing: reason), "systemError": isWanted ? nil : systemError
        ])
        systemError = nil
        if !isWanted { keeper?.putAside(why: "connection-lost", ["why": String(describing: reason), "connection": connection]) }
    }

    /// The same while the connection stands, every ten minutes: the heartbeat comes 2,880 times a day.
    func writeTrafficNowAndThen(_ traffic: IBFrameTraffic?, history: LogFields = [:], now: Date) {
        if let trafficAt, trafficAt.connection == connection, now.timeIntervalSince(trafficAt.time) < 600 { return }
        trafficAt = (connection, now)
        writeTraffic(traffic, history: history)
    }

    /// The frames of the connection beside the messages that were written or counted: when the numbers agree, none is missing in the log.
    func writeTraffic(_ traffic: IBFrameTraffic?, history: LogFields = [:]) {
        guard !isSilent, let traffic else { return }
        log.write(.gateway, "traffic", ([
            "connection": connection, "framesIn": traffic.framesIn, "bytesIn": traffic.bytesIn, "framesOut": traffic.framesOut,
            "bytesOut": traffic.bytesOut, "messagesIn": messagesIn, "messagesOut": messagesOut, "skipped": skipped
        ] as LogFields).with(history))
    }

    // MARK: - Messages from the Gateway

    func received(_ event: IBEvent, frame: Data, now: Date) {
        guard !isSilent else { return }
        messagesIn += 1
        cleaner.learn(from: event)
        if keeper != nil {
            let clean = cleaner.cleaned(event)
            // A message that cannot be encoded again keeps its fields instead: never its own bytes, which hold what was taken out.
            if let clean, let bytes = try? IBMessageCodec.encodeEventPayload(clean, serverVersion: IBServerVersion(serverVersion)) {
                keep(.in, .frame(bytes, serverVersion: serverVersion))
            } else if let clean {
                keep(.in, .fields(LogFields.naming(clean).name) { LogFields.naming(clean).fields })
            } else {
                keep(.in, .frame(frame, serverVersion: serverVersion))
            }
        }
        write(event, now: now)
        settle(event, now: now)
    }

    /// A message that Keel does not know, or cannot read.
    func couldNotRead(_ frame: Data, _ error: any Error, now: Date) {
        guard !isSilent else { return }
        messagesIn += 1
        skipped += 1
        let envelope = try? IBFrameCodec.decodeMessage(fromFramePayload: frame, serverVersion: IBServerVersion(serverVersion))
        // Nobody can take a headline out of a message that cannot be read.
        let isNews = envelope.map { [14, 83, 84, 86].contains($0.messageId) } ?? false
        let begin = isNews ? nil : LogValue.bytes([UInt8](frame.prefix(64)))
        var isKnown = true
        if case IBMessageSchemaError.unsupportedIncomingMessageId(let number) = error {
            isKnown = false
            let read = envelope.map { LogFields([.init(key: "body", value: Self.readable($0))]) } ?? [:]
            log.write(
                .in, "unknown", (["connection": connection, "message": number, "bytes": frame.count] as LogFields).with(read),
                atMostPerMinute: 10
            )
            log.missed("a message that Keel does not know", ["message": number, "bytes": frame.count])
        } else {
            log.write(.in, "unreadable", [
                "connection": connection, "message": envelope?.messageId, "bytes": frame.count, "begins": begin,
                "error": String(describing: error)
            ], atMostPerMinute: 10)
            log.missed("a message that cannot be read", ["message": envelope?.messageId, "bytes": frame.count])
        }
        let kept: LogFields = ["message": envelope?.messageId, "bytes": frame.count, "body": isKnown ? begin : envelope.map(Self.readable)]
        keep(.in, .fields("unread") { kept })
    }

    /// The fields of a message nobody knows: its texts, or its numbered fields.
    static func readable(_ envelope: IBWireMessageEnvelope) -> LogValue {
        switch envelope.encoding {
        case .classic:
            .list(envelope.body.split(separator: 0, omittingEmptySubsequences: false).map { .text(String(decoding: $0, as: UTF8.self)) })
        case .protobuf: IBUnknownFields.read(envelope.body).map(LogValue.fields) ?? .bytes([UInt8](envelope.body))
        }
    }

    private func write(_ event: IBEvent, now: Date) {
        func about(_ reqId: Int32) -> LogFields { questions.subject(of: reqId) }
        func count(_ name: String, _ reqId: Int32, _ fields: @autoclosure () -> LogFields) {
            guard !questions.once.contains(reqId) else { return }
            // Thousands of lines a day: the contract stands in full in the line `question` `sent` or `out` of the request.
            let subject = LogFields(about(reqId).filter { $0.key != "conId" })
            log.count(.in, name, of: String(reqId), fields().with(subject))
        }
        /// Each number once, and a list only with its size, its first and its last.
        func list<T>(_ name: String, _ reqId: Int32, _ items: [T], _ say: (T) -> LogValue) {
            log.write(.in, name, ([
                "connection": connection, "request": reqId, "count": items.count, "first": items.first.map(say),
                "last": items.count > 1 ? items.last.map(say) : nil
            ] as LogFields).with(about(reqId)))
        }
        func ofContract(_ contract: IBWireContract) -> LogFields { Self.fields(of: contract) }

        switch event {
        // Prices and what belongs to them.
        case .tickPrice(let tick): count("tick", tick.reqId, ["type": tick.tickType, "price": tick.rawPrice, "size": tick.size])
        case .tickSize(let tick): count("tick", tick.reqId, ["type": tick.tickType, "size": tick.size])
        case .tickGeneric(let tick): count("tick", tick.reqId, ["type": tick.tickType, "value": tick.value])
        case .tickString(let tick): count("tick", tick.reqId, ["type": tick.tickType, "value": tick.value])
        case .tickOptionComputation(let tick):
            count("tick", tick.reqId, ["type": tick.tickType, "volatility": tick.impliedVol, "delta": tick.delta, "price": tick.optPrice])
        case .tickReqParams(let tick): count("tickReqParams", tick.reqId, LogFields(reflecting: tick))
        case .marketDepth(let event):
            count("marketDepth", event.reqId, [
                "place": event.row.position, "operation": event.row.operation, "side": event.row.side, "price": event.row.price, "size": event.row.size
            ])
        case .tickByTick(let tick): count("tickByTick", tick.reqId, LogFields.naming(tick.payload).fields)
        case .pnl(let pnl): count("pnl", pnl.reqId, ["day": pnl.dailyPnL, "unrealized": pnl.unrealizedPnL, "realized": pnl.realizedPnL])
        case .pnlSingle(let pnl):
            count("pnlSingle", pnl.reqId, ["position": pnl.position, "day": pnl.dailyPnL, "unrealized": pnl.unrealizedPnL, "value": pnl.value])
        case .historicalDataUpdate(let update): count("historicalDataUpdate", update.reqId, LogFields(reflecting: update.bar))
        case .marketDataType(let type): count("marketDataType", type.reqId, ["type": type.marketDataType])

        // The account: what changed since the last round.
        case .accountValue(let value):
            rounds[value.accountName, default: AccountRound()].take(
                value.key + (value.currency.isEmpty || value.currency == "USD" ? "" : " " + value.currency), value.value, "accountValue"
            )
        case .accountSummary(let row): rounds[row.account, default: AccountRound()].take(row.tag, row.value, "accountSummary")
        case .accountUpdateTime(let time):
            roundTime = time.timeStamp
            endRound()
        case .accountDataEnd: endRound(isWhole: true)
        case .accountSummaryEnd: endRound(isWhole: true)
        case .portfolioValue(let value):
            log.count(.in, "portfolioValue", of: Self.name(of: value.contract, in: value.accountName), ([
                "account": value.accountName,
                "position": value.position, "price": value.marketPrice, "value": value.marketValue, "averageCost": value.averageCost,
                "unrealized": value.unrealizedPNL, "realized": value.realizedPNL
            ] as LogFields).with(ofContract(value.contract)))
        case .position(let position):
            log.count(
                .in, "position", of: Self.name(of: position.contract, in: position.account),
                (["account": position.account, "position": position.position, "averageCost": position.avgCost] as LogFields).with(ofContract(position.contract))
            )

        // Orders, in full. The lists repeat them every few seconds: a repetition that says nothing new is counted.
        case .openOrder(let open):
            order("openOrder", open.orderId, open.order.permId, (["symbol": open.contract.symbol] as LogFields).with(LogFields(reflecting: open)), now)
        case .orderStatus(let status):
            order("orderStatus", status.orderId, status.permId, LogFields(reflecting: status).with(about(status.orderId)), now)
        case .completedOrder(let done):
            order("completedOrder", done.order.orderId ?? 0, done.order.permId, (["symbol": done.contract.symbol] as LogFields).with(LogFields(reflecting: done)), now)
        case .executionDetails(let fill):
            let fields: LogFields = [
                "orderId": fill.execution.orderId, "permId": fill.execution.permId, "tradeDate": schedule.tradeDate(at: now)
            ]
            log.writeWhenChanged(
                .in, "executionDetails", of: fill.execution.execId,
                fields.with(ofContract(fill.contract)).with(LogFields(reflecting: fill.execution))
            )
        case .commissionAndFeesReport(let event):
            log.writeWhenChanged(
                .in, "commissionAndFeesReport", of: event.report.execId,
                (["tradeDate": schedule.tradeDate(at: now)] as LogFields).with(LogFields(reflecting: event.report))
            )
        case .openOrdersEnd, .completedOrdersEnd, .positionEnd:
            log.count(.in, String(describing: event), of: "list")

        // Answers: how many parts, the first and the last.
        case .historicalData(let data): list("historicalData", data.reqId, data.bars) { .fields(LogFields(reflecting: $0)) }
        case .historicalTicks(let data): list("historicalTicks", data.reqId, data.ticks) { .fields(LogFields(reflecting: $0)) }
        case .historicalTicksBidAsk(let data): list("historicalTicksBidAsk", data.reqId, data.ticks) { .fields(LogFields(reflecting: $0)) }
        case .historicalTicksLast(let data): list("historicalTicksLast", data.reqId, data.ticks) { .fields(LogFields(reflecting: $0)) }
        case .historicalSchedule(let data): list("historicalSchedule", data.reqId, data.sessions) { .fields(LogFields(reflecting: $0)) }
        case .histogramData(let data): list("histogramData", data.reqId, data.entries) { .fields(LogFields(reflecting: $0)) }
        case .scannerData(let data): list("scannerData", data.reqId, data.elements) { .fields(ofContract($0.contract)) }
        // Its first line would say what somebody searched for.
        case .symbolSamples(let data):
            log.write(.in, "symbolSamples", ["connection": connection, "request": data.reqId, "count": data.contractDescriptions.count])
        case .contractData(let data):
            count("contractData", data.reqId, ofContract(data.contract).with(["conId": data.contract.conId, "minTick": data.contractDetails.minTickDouble]))
        case .secDefOptParameter(let data):
            count("secDefOptParameter", data.reqId, [
                "exchange": data.exchange, "tradingClass": data.tradingClass, "expirations": data.expirations.count, "strikes": data.strikes.count,
                "firstExpiration": data.expirations.min(), "lastExpiration": data.expirations.max(), "lowest": data.strikes.min(),
                "highest": data.strikes.max()
            ])
        case .marketRule(let rule):
            log.write(.in, "marketRule", ["connection": connection, "rule": rule.marketRuleId, "count": rule.priceIncrements.count])
        case .marketDepthExchanges, .scannerParameters, .smartComponents:
            log.write(.in, LogFields.naming(event).name, ["connection": connection])
        case .currentTime(let time): log.count(.in, "currentTime", of: "heartbeat", ["time": time.currentTime])
        case .currentTimeInMillis(let time): log.count(.in, "currentTime", of: "heartbeat", ["time": time.currentTimeInMillis])

        // News: when, from whom and how long, never what they say.
        case .tickNews(let news): count("tickNews", news.reqId, ["provider": news.providerCode, "articleId": news.articleId])
        case .historicalNews(let news):
            count("historicalNews", news.reqId, ["provider": news.providerCode, "articleId": news.articleId, "time": news.time])
        case .newsArticle(let article):
            log.write(.in, "newsArticle", [
                "connection": connection, "request": article.reqId, "type": article.articleType, "textLength": article.articleText.utf8.count
            ])
        case .newsBulletin(let bulletin):
            log.write(.in, "newsBulletin", [
                "connection": connection, "bulletinId": bulletin.newsMsgId, "type": bulletin.newsMsgType, "exchange": bulletin.originatingExch,
                "textLength": bulletin.newsMessage.utf8.count
            ])

        case .tickSnapshotEnd(let end) where questions.once.contains(end.reqId): break

        // The session, its settings and errors, and whatever else comes, in full.
        default:
            let (name, fields) = LogFields.naming(event)
            log.write(.in, name, (["connection": connection] as LogFields).with(fields))
        }
    }

    private func order(_ name: String, _ orderId: Int32, _ permId: Int64?, _ fields: LogFields, _ now: Date) {
        let known = permId.flatMap { $0 != 0 ? $0 : nil }
        log.writeWhenChanged(
            .in, name, of: known.map { "perm \($0)" } ?? "order \(orderId)",
            (["connection": connection, "orderId": orderId, "permId": known, "tradeDate": schedule.tradeDate(at: now)] as LogFields).with(fields)
        )
    }

    private func endRound(isWhole: Bool = false) {
        for account in rounds.keys.sorted() {
            guard let (name, count, changed) = rounds[account]?.end() else { continue }
            log.write(.in, name, [
                "connection": connection, "account": account.isEmpty ? nil : account, "values": count, "changed": changed, "whole": isWhole,
                "time": roundTime
            ])
        }
    }

    /// The same contract can be held in two accounts of one Gateway.
    private static func name(of contract: IBWireContract, in account: String) -> String {
        let name = contract.conId.map(String.init) ?? contract.symbol
        return account.isEmpty ? name : "\(name) \(account)"
    }

    // MARK: - Messages to the Gateway

    /// Written before the bytes leave, so that the line of an order is there even when Keel ends in the next moment. Without a file the
    /// message leaves all the same.
    func leaves(_ request: IBRequest, question: IBQuestion.ID?, now: Date) {
        guard !isSilent else { return }
        messagesOut += 1
        cleaner.learn(from: request)
        let clean = cleaner.cleaned(request)
        if keeper != nil {
            if let bytes = try? IBMessageCodec.encodeRequestPayload(clean ?? request, serverVersion: IBServerVersion(serverVersion)) {
                keep(.out, .frame(bytes, serverVersion: serverVersion))
            } else {
                let kept = clean ?? request
                keep(.out, .fields(LogFields.naming(kept).name) { LogFields.naming(kept).fields })
            }
        }
        let (name, fields) = LogFields.naming(request)
        if isOfOneTimeQuote(request) {
            // Its round has one line (`IBOneTimeQuotes`).
        } else if IBQuestionBook.isRepeated(request) {
            log.count(.out, name, of: "repeated")
        } else {
            var line: LogFields = ["connection": connection, "question": question]
            if IBQuestionBook.isAboutAnOrder(request) { line["tradeDate"] = schedule.tradeDate(at: now).logValue }
            log.write(.out, name, line.with(fields), atOnce: IBQuestionBook.isAboutAnOrder(request))
        }
        if let question { questions.sent(question, now: now, log: log) }
    }

    private func isOfOneTimeQuote(_ request: IBRequest) -> Bool {
        if case .cancelMktData(let end) = request { questions.once.contains(end.reqId) } else { IBQuestionBook.isOnce(request) }
    }

    func didNotLeave(_ request: IBRequest, question: IBQuestion.ID?, _ error: any Error, now: Date) {
        log.write(.out, "failed", ["connection": connection, "message": LogFields.naming(request).name, "question": question, "error": String(describing: error)])
        if let question { drop(question, why: "it could not be written: \(error)", now: now) }
    }

    /// The lock kept it back (`H01`): it never left, so nothing stands under `out`.
    func keptBack(_ request: IBRequest, question: IBQuestion.ID?, switches: IBReadOnlySwitch, now: Date) {
        guard !isSilent else { return }
        log.write(.order, "kept-back", [
            "connection": connection, "message": LogFields.naming(request).name, "question": question, "why": "Keel may only read",
            "keel": switches.isOwnOn, "forced": switches.isForced
        ])
        drop(question, why: "Keel may only read", now: now)
    }

    // MARK: - Questions

    func ask(_ request: IBRequest, by place: String, now: Date) -> IBQuestion.ID? {
        guard !isSilent else { return nil }
        return questions.ask(request, by: place, connection: connection, now: now, log: log)
    }

    func drop(_ question: IBQuestion.ID?, why: String, now: Date) {
        if let question { questions.end(question, "dropped", why: why, now: now, log: log) }
    }

    /// Whoever waited does so no longer. Nothing happens when the answer has come.
    func giveUp(_ question: IBQuestion.ID?, why: String, now: Date) {
        if let question { questions.end(question, "given-up", why: why, now: now, log: log) }
    }

    func giveUp(request reqId: Int32, why: String, now: Date) { giveUp(questions.open(.request(reqId)), why: why, now: now) }

    private func endQuestions(why: String, now: Date) {
        for id in questions.allOpen { giveUp(id, why: why, now: now) }
        questions.tellOneTimeQuotes(now: now, isLast: true, log: log)
    }

    /// IB's servers are away: what was asked once gets no answer any more. Lines wait on.
    func loseAnswers(now: Date) {
        for id in questions.allOpen where questions[id]?.isStream == false { giveUp(id, why: "IBKR's servers are away", now: now) }
    }

    private func settle(_ event: IBEvent, now: Date) {
        guard let (key, isPart) = IBQuestionBook.key(answeredBy: event) else { return }
        let status: String? = switch event {
        case .orderStatus(let status): status.status
        case .openOrder(let open): open.orderState.status
        default: nil
        }
        let isWorking = status.map { ["Submitted", "PreSubmitted", "PendingSubmit", "ApiPending"].contains($0) } ?? false
        questions.answered(key, isPart: isPart, isWorking: isWorking, now: now, log: log)
    }

    /// `162`, "HMDS query returned no data", for candles of the exchange `EARLY`: hardly anybody trades there, so a short stretch without
    /// a trade is the usual answer to a question about it, and no trouble that somebody has to read of.
    func isEmptyEarlyHour(_ error: IBClassifiedError) -> Bool {
        guard error.category == .historicalNoData, error.id != IBWireSentinels.noValidId else { return false }
        return questions.subject(of: error.id).all.contains { $0.key == "exchange" && $0.value == IBBroker.earlyVenue.logValue }
    }

    func refused(_ error: IBClassifiedError, now: Date) {
        guard !error.isNonFailingNotice, error.id != IBWireSentinels.noValidId else { return }
        if isEmptyEarlyHour(error) {
            if let id = questions.open(.request(error.id)) { questions.end(id, "answered", why: "no trades in this time", now: now, log: log) }
            return
        }
        for key in [IBQuestion.Key.request(error.id), .order(error.id)] {
            if let id = questions.open(key) { questions.end(id, "refused", why: "\(error.code) \(error.message)", now: now, log: log) }
        }
    }

    // MARK: - Lines

    func linesChanged(from before: [IBLineOwner: Int32?], to after: [IBLineOwner: Int32?], budget: MarketDataBudget) {
        guard !isSilent else { return }
        func write(_ event: String, _ owner: IBLineOwner, _ number: Int32?) {
            log.write(.line, event, ([
                "for": owner.logName, "request": number, "used": budget.activeSharedLineCount, "budget": budget.effectiveSharedLineCeiling
            ] as LogFields).with(owner.logSubject).with(budget.readers(of: owner)))
        }
        for (owner, number) in after {
            let known = before[owner]
            if let known, known == number { continue }
            switch (known, number) {
            case (nil, let number?): write("opened", owner, number)
            case (.some(nil), let number?): write("got-one", owner, number)
            case (.some(.some), let number?): write("renewed", owner, number)
            case (.some(.some), nil): write("taken-away", owner, nil)
            case (_, nil): write("waits", owner, nil)
            }
        }
        for (owner, number) in before where after[owner] == nil { write("closed", owner, number) }
    }

    // MARK: - Private

    private func keep(_ direction: LastMinutesMessage.Direction, _ content: LastMinutesMessage.Content) {
        keeper?.keep(LastMinutesMessage(direction: direction, connection: connection, content: content))
    }

    /// An option by IB's own name, or by its expiry, strike and right where that is not known.
    private static func name(of contract: IBWireContract) -> String? {
        if let name = contract.localSymbol, !name.isEmpty { return name }
        guard contract.secType == "OPT", let strike = contract.strike else { return nil }
        return [contract.lastTradeDateOrContractMonth, KeelFormat.decimal(strike), contract.right].compactMap { $0 }.joined(separator: " ")
    }

    /// What a line about a contract of the wire says of it.
    static func fields(of contract: IBWireContract) -> LogFields {
        [
            "symbol": contract.symbol, "contract": contract.secType == "STK" ? nil : name(of: contract), "conId": contract.conId,
            // The Early hour and the weekend are asked for beside SMART, with the same contract.
            "exchange": contract.exchange == IBBroker.earlyVenue ? contract.exchange : nil
        ]
    }
}

/// The values of the account since the last line about them.
private struct AccountRound {
    private var known: [String: String] = [:]
    private var changed: [LogFields.Field] = []
    private var count = 0
    private var name = "accountValue"

    /// The time is sent in the middle of a round, and the summary comes beside it.
    mutating func take(_ key: String, _ value: String, _ name: String) {
        count += 1
        self.name = name
        guard known[key] != value else { return }
        known[key] = value
        changed.append(.init(key: key, value: Double(value).map(LogValue.number) ?? .text(value)))
    }

    mutating func end() -> (String, Int, LogFields)? {
        guard count > 0 else { return nil }
        defer { (changed, count) = ([], 0) }
        return (name, count, LogFields(changed))
    }
}

extension IBLineOwner {
    var logName: String {
        switch self {
        case .quote: "quote"
        case .depth: "book"
        case .tape: "prints"
        case .bars: "candles"
        case .position: "position"
        }
    }

    var logSubject: LogFields {
        switch self {
        case .quote(let target), .depth(let target), .tape(let target): IBLogbook.fields(of: target.wireContract)
        case .bars(let key): IBLogbook.fields(of: key.target.wireContract).with(["size": key.barSizeSetting, "span": key.duration, "extended": !key.useRTH])
        case .position(let conId): ["conId": conId]
        }
    }
}

extension MarketDataBudget {
    /// For whom a line is open.
    func readers(of owner: IBLineOwner) -> LogFields {
        guard case .quote(let target) = owner,
              let entry = (activeQuoteLines + waitingQuoteLines).first(where: { $0.target.key == target.key }) else { return [:] }
        return ["onScreen": entry.foregroundReaderCount, "alerts": entry.alertReaderCount, "orders": entry.orderReaderCount]
    }
}

/// The numbered fields of a message in the newer form, when nobody knows their names.
enum IBUnknownFields {
    static func read(_ body: Data, depth: Int = 0) -> LogFields? {
        var fields: [LogFields.Field] = []
        let bytes = [UInt8](body)
        var place = 0
        func varint() -> UInt64? {
            var (value, shift) = (UInt64(0), UInt64(0))
            while place < bytes.count, shift < 64 {
                let byte = bytes[place]
                place += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
            return nil
        }
        func fixed(_ count: Int) -> UInt64? {
            guard place + count <= bytes.count else { return nil }
            defer { place += count }
            return bytes[place..<(place + count)].reversed().reduce(0) { $0 << 8 | UInt64($1) }
        }
        while place < bytes.count {
            guard let tag = varint(), tag >> 3 > 0 else { return nil }
            let key = "field\(tag >> 3)"
            switch tag & 7 {
            case 0:
                guard let value = varint() else { return nil }
                fields.append(.init(key: key, value: .integer(Int(truncatingIfNeeded: value))))
            case 1:
                guard let value = fixed(8) else { return nil }
                fields.append(.init(key: key, value: .number(Double(bitPattern: value))))
            case 5:
                guard let value = fixed(4) else { return nil }
                fields.append(.init(key: key, value: .integer(Int(value))))
            case 2:
                guard let length = varint(), length <= UInt64(bytes.count - place) else { return nil }
                let part = Data(bytes[place..<(place + Int(length))])
                place += Int(length)
                if let text = String(data: part, encoding: .utf8), !text.unicodeScalars.contains(where: { $0.value < 0x20 && $0 != "\n" }) {
                    fields.append(.init(key: key, value: .text(text)))
                } else if depth < 8, let inside = read(part, depth: depth + 1) {
                    fields.append(.init(key: key, value: .fields(inside)))
                } else {
                    fields.append(.init(key: key, value: .bytes([UInt8](part))))
                }
            default: return nil
            }
        }
        return LogFields(fields)
    }
}
