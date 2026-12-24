import Foundation
import Testing
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import KeelTestSupport
@testable import KeelWire

/// Faults of the days to come, played with the mock gateway and then told from the log alone.
@Suite("A53: the log of IB Gateway", .timeLimit(.minutes(2)))
struct LoggedGatewayTests {
    /// A log in a folder of its own.
    struct Room {
        let root: URL
        let writer: LogWriter
        let minutes: LastMinutes
        let reader: LogReader

        init(macClock: any KeelClock = SystemClock()) throws {
            root = FileManager.default.temporaryDirectory.appending(path: "keel-a53-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            writer = LogWriter(
                rootDirectory: root, about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"), macClock: macClock,
                limits: LogLimits(longestWait: .seconds(60))
            )
            minutes = LastMinutes(writer: writer)
            reader = LogReader(rootDirectory: root)
        }

        func lines(_ kind: LogKind, _ event: String? = nil) -> [LogLine] {
            writer.writeWhatWaits()
            return reader.lines(kind: kind, event: event)
        }

        var aside: [String] {
            minutes.writeWhatWaits()
            return LastMinutes.aside(in: writer.folder).map(\.lastPathComponent)
        }

        func end() {
            minutes.end()
            writer.end(why: "test")
            try? FileManager.default.removeItem(at: root)
        }
    }

    private static func limit(_ side: OrderSide, _ quantity: Int, _ price: Double) -> BrokerOrderRequest {
        BrokerOrderRequest(contract: BrokerRig.apple, side: side, orderType: "LMT", quantity: quantity, limitPrice: price)
    }

    @Test("Every frame of a connection is in the log: the numbers of both ends agree, a message Keel cannot read too")
    func nothingIsMissing() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        await rig.gateway.say(WireMessage("BondContractData", ["reqId": 1, "contract": WireMessage("Contract", ["conId": 500_001])]))
        try await rig.until("the message is counted") { await rig.broker.gatewayInfo().unreadMessages == 1 }
        await rig.broker.disconnect()
        let traffic = try #require(room.lines(.gateway, "traffic").last)
        #expect(traffic["framesIn"] == traffic["messagesIn"] && (traffic["framesIn"]?.integer ?? 0) > 50)
        #expect(traffic["framesOut"] == traffic["messagesOut"] && (traffic["framesOut"]?.integer ?? 0) > 10)
        #expect(traffic["skipped"]?.integer == 1)
        // The same number stands in the last minutes.
        room.minutes.writeWhatWaits()
        let folder = try #require(await room.minutes.putAsideNow([:]))
        let kept = try LastMinutesRecord.readFolder(folder)
        #expect(kept.count { $0.direction == .in } == traffic["framesIn"]?.integer)
        #expect(kept.count { $0.direction == .out } == traffic["framesOut"]?.integer)
        await rig.gateway.shutDown()
        room.end()
    }

    @Test("An order stays at Sending: the log has its line before the bytes, the question without an answer, and the last minutes")
    func noAnswerToAnOrder() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(configure: { $0.orderAnswerSeconds = 3 }, keelLog: room.writer.log, lastMinutes: room.minutes)
        await rig.gateway.hang()
        let placing = Task { try await rig.broker.placeOrder(Self.limit(.buy, 5, 200)) }
        try await rig.until("the log says that no answer came") { !room.lines(.order, "no-answer").isEmpty }
        let sent = try #require(room.lines(.out, "placeOrder").first)
        let orderId = try #require(sent["orderId"]?.integer)
        let question = try #require(sent["question"]?.integer)
        #expect(sent["order"]?.fields?["lmtPrice"]?.number == 200 && sent["contract"]?.fields?["symbol"]?.text == "AAPL")
        #expect(room.lines(.in, "orderStatus").allSatisfy { $0["orderId"]?.integer != orderId })
        #expect(room.lines(.question, "answered").allSatisfy { $0["question"]?.integer != question })
        #expect(room.lines(.order, "status").contains { $0["orderId"]?.integer == orderId && $0["result"]?.text == "sending" })
        try await rig.until("the question is named as open") {
            room.lines(.question, "open").contains { line in line["questions"]?.list?.contains { $0.fields?["question"]?.integer == question } == true }
        }
        try await rig.until("the last minutes are put aside") { room.aside.contains { $0.contains("order-without-answer") } }
        await rig.gateway.resume()
        _ = try? await placing.value
        await rig.end()
        room.end()
    }

    @Test("The connection is lost and comes back: when, why, how often it was tried, and what was asked for again")
    func outage() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        _ = try await rig.after { await rig.gateway.dropConnections() } until: { if case .outageRecovered = $0 { true } else { nil } }
        let lost = try #require(room.lines(.gateway, "lost").first)
        #expect(lost["connection"]?.integer == 1 && lost["why"]?.text?.isEmpty == false)
        #expect(room.lines(.gateway, "coming-back").first?["attempt"]?.integer == 1)
        let again = try #require(room.lines(.gateway, "connected").last)
        #expect(again["connection"]?.integer == 2 && again["asksAgain"]?.flag == true)
        #expect(room.lines(.gateway, "recovered").count == 1)
        #expect(room.lines(.gateway, "opening").first?["isThisMac"]?.flag == false)
        #expect(room.aside.contains { $0.contains("connection-lost") })
        // IB's servers behind a connection that holds.
        _ = try await rig.after {
            await rig.gateway.loseServer()
            await rig.gateway.restoreServer(keepingData: true)
        } until: { if case .outageRecovered = $0 { true } else { nil } }
        #expect(room.lines(.gateway, "ibkr-lost").first?["code"]?.integer == 1100)
        #expect(room.lines(.gateway, "ibkr-back").first?["keptTheLines"]?.flag == true)
        await rig.end()
        room.end()
    }

    @Test("A chart has a hole: the log says how many candles came, how many were used and where some are missing")
    func holes() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        let bars = try await rig.broker.bars(
            contract: BrokerRig.apple, interval: .minute5, query: BarQuery(durationTradingDays: 1), extendedHours: false, keepUpToDate: false
        )
        let line = try #require(room.lines(.data, "candles").last { $0["exchange"]?.text == "SMART" })
        #expect(line["used"]?.integer == bars.count && line["holes"]?.integer == 0 && line["symbol"]?.text == "AAPL")
        let answer = try #require(room.lines(.in, "historicalData").last)
        #expect(answer["first"]?.fields?["open"] != nil && answer["count"] != nil)
        await rig.broker.noteCandles(
            IBWireContract(symbol: "AAPL"), interval: .minute5, came: bars.count, bars: Array(bars[..<3] + bars[5...]), until: nil
        )
        let hole = try #require(room.lines(.data, "candles").last)
        #expect(hole["came"]?.integer == bars.count && hole["used"]?.integer == bars.count - 2 && hole["holes"]?.integer == 1)
        #expect(hole["firstHole"] != nil)
        await rig.end()
        room.end()
    }

    @Test("The figures of the account differ from TWS: each round has what changed, and repetitions say nothing twice")
    func accountRounds() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        let rounds = room.lines(.in).filter { ["accountValue", "accountSummary"].contains($0.event) }
        let first = try #require(rounds.first { $0["changed"]?.fields?["NetLiquidation"] != nil })
        let shown = await rig.broker.accountFigures()
        #expect(first["changed"]?.fields?["NetLiquidation"]?.number == shown.netLiquidation)
        #expect(rounds.count < 10 && (first["values"]?.integer ?? 0) > 5)
        await rig.end()
        room.end()
    }

    @Test("A search is never answered: the question is given up with its reason, and what was typed stands nowhere")
    func searchWithoutAnswer() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(configureClient: { $0.requestAnswerSeconds = 20 }, keelLog: room.writer.log, lastMinutes: room.minutes)
        await rig.gateway.hang()
        await #expect(throws: (any Error).self) { _ = try await rig.client.searchSymbols(pattern: "ZWIEBEL") }
        let given = try #require(room.lines(.question, "given-up").last { $0["message"]?.text == "reqMatchingSymbols" })
        #expect(given["why"]?.text == "no answer in time" && given["for"]?.text == "searchSymbols")
        #expect(room.lines(.question, "sent").contains { $0["question"] == given["question"] })
        #expect(room.lines(.out, "reqMatchingSymbols").first?["pattern"]?.text == "(hidden)")
        #expect(try Self.everything(in: room).firstRange(of: Data("ZWIEBEL".utf8)) == nil)
        await rig.gateway.resume()
        await rig.end()
        room.end()
    }

    @Test("What the lock keeps back stands in the log by its name and with the switch, and never as a message that left (H01)")
    func keptBack() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        let order = try await rig.broker.placeOrder(Self.limit(.buy, 5, 200))
        let left = room.lines(.out, "placeOrder").count
        #expect(left == 1)
        rig.client.readOnly.set(true)
        // Past the broker, which says no by itself before anything is written.
        let number = try #require(order.id.split(separator: "-").last.flatMap { Int32($0) })
        await #expect(throws: IBClientError.readOnly) { try await rig.client.send(.cancelOrder(IBCancelOrderRequest(orderId: number))) }
        await #expect(throws: IBClientError.readOnly) { try await rig.client.send(.reqGlobalCancel(IBGlobalCancelRequest())) }
        let kept = room.lines(.order, "kept-back")
        #expect(kept.map { $0["message"]?.text } == ["cancelOrder", "reqGlobalCancel"])
        #expect(kept.allSatisfy { $0["keel"] == .flag(true) && $0["forced"] == .flag(false) })
        #expect(room.lines(.out, "placeOrder").count == left && room.lines(.out, "cancelOrder").isEmpty && room.lines(.out, "reqGlobalCancel").isEmpty)
        await rig.end()
        room.end()
    }

    @Test("Three orders, a refusal and a lost connection: the messages in the log give every order the same last state")
    func ordersFromTheLog() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        let first = try await rig.broker.placeOrder(Self.limit(.buy, 5, 200))
        _ = try await rig.broker.placeOrder(Self.limit(.buy, 7, 199))
        await rig.gateway.refuseNextOrder(code: 201, text: "Order rejected - reason:Too much.")
        await #expect(throws: BrokerError.self) { _ = try await rig.broker.placeOrder(Self.limit(.buy, 9, 198)) }
        try await rig.after { try await rig.broker.cancelOrder(id: first.id) } until: {
            if case .orderCancelled(_, first.id, _, _) = $0 { true } else { nil }
        }
        _ = try await rig.after { await rig.gateway.dropConnections() } until: { if case .outageRecovered = $0 { true } else { nil } }

        let refused = try #require(room.lines(.order, "refused").first)
        #expect(refused["code"]?.integer == 201 && refused["why"]?.text == "Too much" && refused["symbol"]?.text == "AAPL")
        #expect(room.lines(.error, "taken").contains { $0["madeOfIt"]?.text == "the answer to what was just sent" })
        #expect(room.aside.contains { $0.contains("order-refused") })

        let registry = await rig.broker.registry
        let told = LoggedOrders(room.reader.lines(), clientId: await rig.client.configuration.clientId)
        let real = Dictionary(registry.entries.values.map { ($0.permId.map(String.init) ?? $0.id, LoggedOrders.say($0)) }) { $1 }
        #expect(told.last == real)
        #expect(told.steps.contains { $0.status == .cancelled } && told.steps.contains { $0.status == .inactive })
        await rig.end()
        room.end()
    }

    // MARK: - What came with A49, A57 and G01

    @Test("The Gateway is signed in to another account: the log says when, and neither number stands in a file, masked or not")
    func anotherAccount() async throws {
        let room = try Room()
        var first = WireScenarioBuilder.paperDay()
        first.accountId = "DU7654321"
        first.cashAccounts = [("DU7659876", 10_000)]
        let paper: AccountNumber = "DU7654321", second: AccountNumber = "DU7659876", live: AccountNumber = "U7651234"
        let rig = try await BrokerRig.connected(first, configureClient: { $0.admitsLiveAccounts = true }, keelLog: room.writer.log, lastMinutes: room.minutes)
        #expect(room.lines(.gateway, "account-shown").count == 1)

        // A second account of the same Gateway: the values of each stand apart.
        try await rig.broker.showAccount(second)
        #expect(room.lines(.gateway, "account-wanted").last?["isAtThisGateway"]?.flag == true)
        let shown = try #require(room.lines(.gateway, "account-shown").last)
        #expect(shown["account"] != shown["formerAccount"] && shown["account"]?.text?.hasPrefix("DU000000") == true)
        let accounts = Set(room.lines(.in).filter { ["accountValue", "accountSummary"].contains($0.event) }.map { $0["account"]?.text })
        #expect(accounts.count == 2 && !accounts.contains(nil))

        // An order for the account that is not on show does not leave.
        await #expect(throws: BrokerError.self) {
            _ = try await rig.broker.placeOrder(BrokerOrderRequest(
                accountId: paper, contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200
            ))
        }
        #expect(room.lines(.order, "not-sent").first?["account"] == shown["formerAccount"] && room.lines(.out, "placeOrder").isEmpty)

        var other = WireScenarioBuilder.paperDay()
        other.accountId = live.text
        let next = other
        _ = try await rig.after { await rig.gateway.signIn(to: next) } until: {
            if case .connectionChanged(let state) = $0, state.accountId == live { true } else { nil }
        }
        #expect(room.lines(.gateway, "account-shown").last?["account"]?.text == "U0000000")
        await #expect(throws: BrokerError.self) { try await rig.broker.showAccount(paper) }
        #expect(room.lines(.gateway, "account-not-reached").last?["account"] == shown["formerAccount"])
        let all = try Self.everything(in: room)
        for word in ["765432", "765987", "765123", "\u{2022}4321", "\u{2022}9876", "\u{2022}1234"] {
            #expect(all.firstRange(of: Data(word.utf8)) == nil, "\(word) stands in a file")
        }
        await rig.end()
        room.end()
    }

    @Test("The hours of a contract on EARLY: the question names the exchange and has its answer, and so has the one IBKR refuses")
    func hoursOnEarly() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(WireScenarioBuilder.upgradedEvening(), keelLog: room.writer.log, lastMinutes: room.minutes)
        #expect(try await rig.broker.aroundTheClockHours(for: BrokerRig.apple).isTraded)
        #expect(try await !rig.broker.aroundTheClockHours(for: AroundTheClockGatewayTests.overTheCounter.get()).isTraded)
        for (symbol, end, isTraded) in [("AAPL", "answered", true), ("OTCEX", "refused", false)] {
            let asked = try #require(room.lines(.question, "asked").last { line in
                line["exchange"]?.text == "EARLY" && line["message"]?.text == "reqContractData" && line["symbol"]?.text == symbol
            })
            #expect(room.lines(.question, end).contains { $0["question"] == asked["question"] }, "\(symbol)")
            #expect(room.lines(.data, "early-hours").last { $0["symbol"]?.text == symbol }?["isTraded"]?.flag == isTraded)
        }
        await rig.end()
        room.end()
    }

    @Test("A cancel that IBKR refuses: the question ends as refused, the order goes back, and the last minutes are put aside")
    func refusedCancel() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        let order = try await rig.broker.placeOrder(Self.limit(.buy, 5, 200))
        await rig.gateway.refuseNext("CancelOrderRequest", code: 161, text: "Cancel attempted when order is not in a cancellable state")
        try await rig.after { try await rig.broker.cancelOrder(id: order.id) } until: {
            if case .orderCancelRefused(_, order.id, 161, _) = $0 { true } else { nil }
        }
        let question = try #require(room.lines(.question, "asked").last { $0["message"]?.text == "cancelOrder" })
        #expect(room.lines(.question, "refused").contains { $0["question"] == question["question"] && $0["why"]?.text?.contains("161") == true })
        let refused = try #require(room.lines(.order, "cancel-refused").first)
        #expect(refused["code"]?.integer == 161 && refused["orderId"]?.integer == order.orderId && refused["symbol"]?.text == "AAPL")
        #expect(room.lines(.error, "taken").contains { $0["madeOfIt"]?.text == "not cancelled" })
        #expect(room.aside.contains { $0.contains("cancel-refused") })
        await rig.end()
        room.end()
    }

    @Test("The script beside LOG.md: one order from its question to its end, one symbol, the runs, and the last minutes decoded")
    func script() async throws {
        let room = try Room()
        let rig = try await BrokerRig.connected(keelLog: room.writer.log, lastMinutes: room.minutes)
        let order = try await rig.broker.placeOrder(Self.limit(.buy, 5, 200))
        try await rig.after { try await rig.broker.cancelOrder(id: order.id) } until: {
            if case .orderCancelled(_, order.id, _, _) = $0 { true } else { nil }
        }
        room.writer.writeWhatWaits()
        _ = await room.minutes.putAsideNow([:])
        let number = try #require(room.lines(.out, "placeOrder").last?["orderId"]?.integer)

        let thread = try await Self.ask(room, ["order", String(number)])
        #expect(thread.contains("placeOrder") && thread.contains("cancelOrder") && thread.contains("Cancelled") && thread.contains("answered"))
        #expect(try await Self.ask(room, ["symbol", "AAPL", "--kind", "order"]).contains("status"))
        #expect(try await Self.ask(room, ["runs"]).contains(room.writer.run))
        let last = try await Self.ask(room, ["last", "noted"])
        #expect(last.contains("placeOrder") && last.contains("openOrder") && last.contains("AAPL") && !last.contains("unreadable"))
        #expect(last.contains("\"lmtPrice\": 200.0") && last.contains("\"symbol\": \"AAPL\""))
        await rig.end()
        room.end()
    }

    private static func ask(_ room: Room, _ question: [String]) async throws -> String {
        let script = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../docs/dev/log.py").standardizedFileURL
        let output = room.root.appending(path: "answer.txt")
        try Data().write(to: output)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = ["python3", "-B", script.path(percentEncoded: false), room.root.path(percentEncoded: false)] + question
        let file = try FileHandle(forWritingTo: output)
        process.standardOutput = file
        process.standardError = file
        try process.run()
        while process.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        let text = try String(contentsOf: output, encoding: .utf8)
        #expect(process.terminationStatus == 0, "\(text.prefix(2_000))")
        return text
    }

    // MARK: - What must not stand in it

    /// Every byte that Keel left in its folder, but for the list of the invented numbers.
    static func everything(in room: Room) throws -> Data {
        room.writer.writeWhatWaits()
        room.minutes.writeWhatWaits()
        var all = Data()
        let files = FileManager.default.enumerator(at: room.writer.folder, includingPropertiesForKeys: nil)
        while let file = files?.nextObject() as? URL { all.append((try? Data(contentsOf: file)) ?? Data()) }
        return all
    }

    @Test("One invented word in every private field, in the older and in the newer form of the messages: none is in a file", arguments: [176, 228])
    func privateWords(serverVersion: Int) throws {
        let room = try Room()
        let book = IBLogbook(log: room.writer.log, keeper: room.minutes)
        let version = IBServerVersion(serverVersion)
        book.connecting(attempt: 1, clientId: 7, versions: 176...228)
        book.bannerCame(IBServerHandshakeBanner(serverVersion: version, connectionTime: "20261204 10:00:00 EST"))
        var order = IBWireOrder()
        (order.account, order.submitter, order.orderRef, order.permId) = ("U7654321", "Quittenmann", "Quittennotiz", 5)
        (order.orderType, order.lmtPrice, order.totalQuantity) = ("LMT", 10, 1)
        let contract = IBWireContract(conId: 1, symbol: "AAPL")
        var state = IBWireOrderState()
        (state.status, state.warningText) = ("Submitted", "Look at account U7654321")
        let fill = IBWireExecution(
            orderId: 3, execId: "1.1", time: "20261204 10:00:00 US/Eastern", acctNumber: "U7654321", exchange: "NYSE", side: "BOT", shares: 1,
            price: 10, orderRef: "Quittennotiz", modelCode: "Quittenmodell", submitter: "U7654322"
        )
        let events: [IBEvent] = [
            .managedAccounts(IBManagedAccountsEvent(accountsList: "U7654321,U7654322")),
            .openOrder(IBOpenOrderEvent(orderId: 3, contract: contract, order: order, orderState: state)),
            .completedOrder(IBCompletedOrderEvent(contract: contract, order: order, orderState: state)),
            .executionDetails(IBExecutionDetailsEvent(reqId: 1, contract: contract, execution: fill)),
            .accountValue(IBAccountValueEvent(key: "AccountCode", value: "U7654321", currency: "", accountName: "U7654321")),
            .accountDataEnd(IBAccountDataEndEvent(accountName: "U7654321")),
            .position(IBPositionEvent(account: "U7654321", contract: contract, position: 1, avgCost: 2)),
            .errorMessage(IBErrorMessageEvent(id: 3, errorTime: nil, errorCode: 201, errorMsg: "Account U7654321 may not", advancedOrderRejectJson: nil)),
            .historicalNews(IBHistoricalNewsEvent(reqId: 4, time: "2026", providerCode: "BZ", articleId: "BZ$1", headline: "Quittenernte")),
            .newsArticle(IBNewsArticleEvent(reqId: 5, articleType: 0, articleText: "Quittengelee")),
            .newsBulletin(IBNewsBulletinEvent(newsMsgId: 1, newsMsgType: 1, newsMessage: "Quittenmeldung", originatingExch: "NYSE")),
            .tickNews(IBTickNewsEvent(reqId: 6, timestamp: 1, providerCode: "BZ", articleId: "BZ$2", headline: "Quittenkuchen", extraData: "Quittensaft"))
        ]
        for event in events {
            let frame = try IBMessageCodec.encodeEventPayload(event, serverVersion: version)
            // As it comes from the wire, so that nothing is tested that the older form does not carry.
            book.received(try IBMessageCodec.decodeEvent(fromFramePayload: frame, serverVersion: version), frame: frame, now: Date())
        }
        var settings = IBApiSettingsConfig()
        settings.trustedIPs = ["10.11.12.13"]
        var requests: [IBRequest] = [
            .placeOrder(IBPlaceOrderRequest(orderId: 3, contract: contract, order: order)),
            .reqMatchingSymbols(IBMatchingSymbolsRequest(reqId: 9, pattern: "Quittensuche")),
            .reqAcctData(IBAccountDataRequest(subscribe: true, acctCode: "U7654321")),
            .exerciseOptions(IBExerciseOptionsRequest(
                orderId: 8, contract: contract, exerciseAction: 1, exerciseQuantity: 1, account: "U7654321", override: false, customerAccount: "U7654322"
            ))
        ]
        if serverVersion >= 219 {
            let config = IBEvent.configResponse(IBConfigResponseEvent(reqId: 2, api: IBApiConfig(settings: settings)))
            book.received(config, frame: try IBMessageCodec.encodeEventPayload(config, serverVersion: version), now: Date())
            requests.append(.updateConfig(IBUpdateConfigRequest(reqId: 2, api: IBApiConfig(settings: settings))))
        }
        for request in requests { book.leaves(request, question: book.ask(request, by: "test", now: Date()), now: Date()) }
        book.refused(IBErrorClassifier.classify(IBErrorMessageEvent(id: 3, errorTime: nil, errorCode: 201, errorMsg: "Account U7654321", advancedOrderRejectJson: nil)), now: Date())

        let all = try Self.everything(in: room)
        for word in ["7654321", "7654322", "Quitten", "10.11.12.13"] {
            #expect(all.firstRange(of: Data(word.utf8)) == nil, "\(word) stands in a file")
        }
        // What is kept can still be read, with an invented number in the place of the real one.
        let folder = room.writer.folder
        let kept = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "bin" }
            .flatMap(LastMinutesRecord.read)
        let orders = kept.compactMap { record -> IBOpenOrderEvent? in
            guard case .frame(let frame, let version) = record.content, record.direction == .in,
                  case .openOrder(let open)? = try? IBMessageCodec.decodeEvent(fromFramePayload: frame, serverVersion: IBServerVersion(version))
            else { return nil }
            return open
        }
        #expect(orders.count == 1 && orders.first?.order.lmtPrice == 10 && orders.first?.order.account == "U0000000")
        room.end()
    }

    @Test("A message that Keel does not know stands there in full, cleaned; one that cannot be read with its number and its beginning")
    func unknownMessages() throws {
        let room = try Room()
        let book = IBLogbook(log: room.writer.log, keeper: room.minutes)
        book.connecting(attempt: 1, clientId: 7, versions: 176...228)
        book.bannerCame(IBServerHandshakeBanner(serverVersion: 228, connectionTime: ""))
        var body = ProtoWriter()
        body.writeString(fieldNumber: 1, "U7654321")
        body.writeInt32(fieldNumber: 2, 42)
        for _ in 0..<15 {
            let frame = try IBFrameCodec.encodeMessagePayload(messageId: 190, encoding: .protobuf, body: body.data)
            book.couldNotRead(frame, IBMessageSchemaError.unsupportedIncomingMessageId(190), now: Date())
        }
        let unknown = room.lines(.in, "unknown")
        #expect(unknown.count == 10 && unknown.first?["message"]?.integer == 190)
        #expect(unknown.first?["body"]?.fields?["field1"]?.text == "U0000000" && unknown.first?["body"]?.fields?["field2"]?.integer == 42)
        let broken = try IBFrameCodec.encodeMessagePayload(messageId: 5, encoding: .protobuf, body: Data(repeating: 0xFF, count: 200))
        book.couldNotRead(broken, IBWireError.unterminatedClassicField, now: Date())
        let unreadable = try #require(room.lines(.in, "unreadable").first)
        #expect(unreadable["message"]?.integer == 5 && unreadable["bytes"]?.integer == 204)
        #expect(unreadable["begins"]?.text?.count == 2 + 128)
        room.end()
    }

    @Test("A line without a word is named every ten seconds for a minute, then every ten minutes; an unanswered order always")
    func whatIsStillOpen() throws {
        let room = try Room()
        let book = IBLogbook(log: room.writer.log, keeper: nil)
        let start = Date(timeIntervalSince1970: 1_796_400_000)
        book.connecting(attempt: 1, clientId: 7, versions: 176...228)
        let tape = IBRequest.reqTickByTickData(IBTickByTickRequest(reqId: 5, contract: IBWireContract(symbol: "AAPL")))
        let order = IBRequest.placeOrder(IBPlaceOrderRequest(orderId: 6, contract: IBWireContract(symbol: "AAPL"), order: IBWireOrder()))
        for request in [tape, order] { book.leaves(request, question: book.ask(request, by: "test", now: start), now: start) }
        for step in 1...360 { book.questions.nameSlow(now: start.addingTimeInterval(Double(step) * 10), log: book.log) }
        let named = room.lines(.question, "open").map { ($0["questions"]?.list ?? []).compactMap { $0.fields?["message"]?.text } }
        #expect(named.count { $0.contains("placeOrder") } == 360)
        #expect((10...13).contains(named.count { $0.contains("reqTickByTickData") }))
        room.end()
    }

    @Test("The list of the open orders does not answer a cancellation: only an order that no longer works, or a refusal, does")
    func answerToACancellation() throws {
        let room = try Room()
        let book = IBLogbook(log: room.writer.log, keeper: nil)
        book.connecting(attempt: 1, clientId: 7, versions: 176...228)
        let now = Date()
        func says(_ status: String) {
            var state = IBWireOrderState()
            state.status = status
            book.received(.openOrder(IBOpenOrderEvent(orderId: 6, contract: IBWireContract(symbol: "AAPL"), order: IBWireOrder(), orderState: state)), frame: Data(), now: now)
        }
        let request = IBRequest.cancelOrder(IBCancelOrderRequest(orderId: 6))
        func cancels() -> Int? {
            let question = book.ask(request, by: "test", now: now)
            book.leaves(request, question: question, now: now)
            return question
        }
        let first = cancels()
        says("Submitted")
        #expect(room.lines(.question, "answered").isEmpty)
        says("PendingCancel")
        #expect(room.lines(.question, "answered").map { $0["question"]?.integer } == [first])
        // One that was given up: the list is no late answer either.
        let second = cancels()
        book.giveUp(second, why: "test", now: now)
        says("Submitted")
        #expect(room.lines(.question, "too-late").isEmpty)
        says("Cancelled")
        #expect(room.lines(.question, "too-late").map { $0["question"]?.integer } == [second])
        room.end()
    }

    // MARK: - Size

    @Test("A whole day with twenty positions, a chain and candles stays under 15 MB")
    func sizeOfADay() throws {
        let clock = TestClock(now: TestClock.canonicalNow.addingTimeInterval(-592 * 60))
        let room = try Room(macClock: clock)
        let book = IBLogbook(log: room.writer.log, keeper: nil)
        book.connecting(attempt: 1, clientId: 7, versions: 176...228)
        func line(_ number: Int32, _ symbol: String) {
            let request = IBRequest.reqMktData(IBMarketDataRequest(reqId: number, contract: IBWireContract(conId: number, symbol: symbol)))
            book.leaves(request, question: book.ask(request, by: "line", now: clock.now), now: clock.now)
        }
        for number in Int32(0)..<20 {
            line(number, "SYM\(number)")
            let pnl = IBRequest.reqPnLSingle(IBPnLSingleRequest(reqId: 100 + number, account: "DU0000000", modelCode: "", conId: number))
            book.leaves(pnl, question: book.ask(pnl, by: "followPositions", now: clock.now), now: clock.now)
        }
        for number in Int32(0)..<80 { line(200 + number, "CHAIN") }
        for minute in 0..<960 {
            let isRegular = (330..<720).contains(minute)
            for number in Int32(0)..<20 {
                for tick in 0..<(isRegular ? 6 : 1) {
                    book.received(.tickPrice(IBTickPriceEvent(reqId: number, tickType: 4, rawPrice: 100.25 + Double(tick), size: 100, attrib: IBTickAttrib())), frame: Data(), now: clock.now)
                    let moved = isRegular ? Double(tick) : 0
                    book.received(.pnlSingle(IBPnLSingleEvent(reqId: 100 + number, position: 100, dailyPnL: 12.34 + moved, unrealizedPnL: 56.78 + moved, realizedPnL: 0, value: 10_025 + moved)), frame: Data(), now: clock.now)
                }
            }
            // The chain is on the screen for an hour of the day, and a chart asks for its candles now and then.
            if (400..<460).contains(minute) {
                for number in Int32(0)..<80 {
                    book.received(.tickPrice(IBTickPriceEvent(reqId: 200 + number, tickType: 1, rawPrice: 3.1, size: 5, attrib: IBTickAttrib())), frame: Data(), now: clock.now)
                }
            }
            for _ in 0..<24 {
                let poll = IBRequest.reqAllOpenOrders
                book.leaves(poll, question: book.ask(poll, by: "sweepOpenOrders", now: clock.now), now: clock.now)
                var order = IBWireOrder()
                (order.permId, order.orderType, order.lmtPrice, order.totalQuantity) = (77, "LMT", 10, 1)
                book.received(.openOrder(IBOpenOrderEvent(orderId: 1, contract: IBWireContract(symbol: "AAPL"), order: order, orderState: IBWireOrderState())), frame: Data(), now: clock.now)
                book.received(.openOrdersEnd, frame: Data(), now: clock.now)
            }
            if minute % 3 == 0 {
                for place in 0..<120 { book.received(.accountValue(IBAccountValueEvent(key: "Key\(place)", value: "\(place < 12 ? minute : 1).25", currency: "USD", accountName: "DU0000000")), frame: Data(), now: clock.now) }
                book.received(.accountUpdateTime(IBAccountUpdateTimeEvent(timeStamp: "10:00")), frame: Data(), now: clock.now)
            }
            // The chain waits for its first prices until noon.
            for _ in 0..<6 {
                clock.advance(by: .seconds(10))
                book.questions.nameSlow(now: clock.now, log: book.log)
                book.writeTrafficNowAndThen(IBFrameTraffic(), now: clock.now)
            }
            if minute % 4 == 0 { room.writer.writeWhatWaits() }
        }
        room.writer.writeWhatWaits()
        let lines = room.reader.lines()
        let size = room.writer.usage().bytes
        print("A53: a day of \(lines.count) lines, \(size / 1_000) kB")
        #expect(size < 15_000_000, "\(size)")
        // No tick is lost in the lines that count them: 390 minutes with six for each of twenty lines, 570 with one, and the chain for an hour.
        let ticks = lines.filter { $0.kind == .in && $0.event == "tick" }.compactMap { $0["count"]?.integer }.reduce(0, +)
        #expect(ticks == 63_000, "\(ticks)")
        #expect(lines.filter { $0.event == "openOrder" }.count == 1)
        room.end()
    }
}
