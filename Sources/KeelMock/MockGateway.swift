import Foundation
import KeelDomain
import KeelWire

/// An IB Gateway in memory: it reads and writes the framed bytes of the wire protocol, so a client is tested with its real codec.
///
/// It answers in the forms a real paper Gateway answered (`docs/dev/GATEWAY-FACTS.md`), keeps an account, an order book and a
/// market (`WireScenario`), and does what a test scripts: trades, fills, orders of other programs, lost connections, restarts.
/// It opens no socket and has no time of its own: every pause runs on the clock it is given.
///
/// ```swift
/// let clock = TestClock()
/// let gateway = MockGateway(WireScenarioBuilder.paperDay(), clock: clock)
/// let client = IBClient(transportFactory: gateway.transportFactory, configuration: IBClientConfiguration(), clock: clock)
/// try await client.connect()
/// await gateway.trade("AAPL", price: 222.10, size: 300)
/// #expect(await gateway.wireFaults.isEmpty)
/// await gateway.shutDown()
/// ```
public actor MockGateway {
    /// Pauses in seconds of the clock. A pause of 0 keeps the order of the messages and leaves no time between them.
    public struct Timing: Sendable, Equatable {
        /// Between the first answer to a preview, a notice alone, and the second with the margins.
        public var previewMargins = 0.0
        /// Between the margins of a preview that is too large and the reason (201).
        public var previewRefusal = 0.0
        /// Between a real order that comes back unaccepted and the reason (201).
        public var refusal = 0.0
        /// From `PendingSubmit` to `Submitted` after a change.
        public var change = 0.0
        /// From `PendingCancel` to `Cancelled`.
        public var cancellation = 0.0
        /// Between the two position messages after a fill: without and with the commission in the average cost.
        public var cost = 0.0
        /// Between a fill and its commission report.
        public var commission = 0.0
        /// Until the Gateway answers again after its restart.
        public var restart = 0.0
        /// From a depth request to its first row. A cancel in between is ignored, as the real one does.
        public var depthStart = 0.0
        /// From a one-time quote to the word that nothing more comes. The figures come at once; IB says up to eleven seconds.
        public var snapshotEnd = 0.0
        /// Until the strikes and expirations of a stock's options come.
        public var optionParameters = 0.0
        /// From a question for the options at one strike to the answer, and to the word that there is no such strike (200).
        public var optionStrike = 0.0
        public var optionRefusal = 0.0
        /// From the request for the quote of an option to its first tick.
        public var optionQuote = 0.0
        /// A question for a whole expiration gives sixty contracts and then nothing for so long, and as long every question about the options
        /// of the same stock hangs (`GATEWAY-FACTS.md`, Dec 24 2026).
        public var wholeExpiration = 0.0

        public init() {}

        public static let immediate = Timing()

        /// The pauses measured on Dec 22 2026.
        public static let recorded: Timing = {
            var timing = Timing()
            timing.previewMargins = 0.9
            timing.previewRefusal = 0.01
            timing.refusal = 0.5
            timing.change = 1
            timing.cancellation = 1
            timing.cost = 0.04
            timing.restart = 20
            timing.depthStart = 6
            timing.snapshotEnd = 11
            timing.optionParameters = 1.8
            timing.optionStrike = 2
            timing.optionRefusal = 1.4
            timing.optionQuote = 2.1
            timing.wholeExpiration = 71
            return timing
        }()
    }

    /// What one login may ask for. Beyond it the Gateway answers 100, 101, 162, 309, 420 or 10190.
    public struct Limits: Sendable, Equatable {
        public var messagesPerSecond = 50
        /// Requests for history in ten minutes; a `BID_ASK` request counts twice.
        public var historyPerTenMinutes = 60
        /// Whether larger bars count toward the 60 as well. IB's documentation names the number for bars of 30 seconds or less.
        public var countsEveryHistory = false
        /// The same request again within this many seconds is refused.
        public var sameHistorySeconds = 15.0
        /// So many requests for one contract, exchange and kind of data within two seconds are too many.
        public var sameContractHistory = 6
        public var quoteLines = 100
        public var depthLines = 3
        /// Three, as the paper Gateway gave on 2026-12-24.
        public var tickByTickLines = 3
        public var scanners = 10
        /// A search within this many seconds after another one is never answered.
        public var secondsBetweenSearches = 1.0

        public init() {}

        /// No limit at all, for tests about something else.
        public static let none: Limits = {
            var limits = Limits()
            limits.messagesPerSecond = .max
            limits.historyPerTenMinutes = .max
            limits.sameHistorySeconds = 0
            limits.sameContractHistory = .max
            limits.quoteLines = .max
            limits.depthLines = .max
            limits.tickByTickLines = .max
            limits.scanners = .max
            limits.secondsBetweenSearches = 0
            return limits
        }()
    }

    /// How the bytes of the messages are cut into the reads of the client.
    public enum Slicing: Sendable, Equatable {
        /// Each message is one read.
        case whole
        /// No read has more than this many bytes.
        case pieces(Int)
        /// Each message comes in two reads, cut after this many bytes.
        case cut(Int)
        /// Everything the Gateway says at one moment is one read.
        case joined
    }

    /// How the Gateway receives a client.
    public enum Welcome: Sendable, Equatable {
        /// `managedAccounts`, `nextValidId`, the client's open orders, the farm messages.
        case usual
        /// `nextValidId` first: a real Gateway does that now and then.
        case accountsLast
        /// The accounts come only when the client asks for them.
        case accountsOnRequest
        /// The version is answered, then nothing more.
        case silent
        /// Not even the version is answered.
        case mute
    }

    /// The program that answers (`A201`). TWS and IB Gateway answer the same interface; a client meets three differences.
    public enum Program: Sendable, Equatable {
        case gateway
        /// Trader Workstation: it gives no answer to the settings of IB Gateway (`ConfigRequest`, `UpdateConfigRequest`), a list on its
        /// own screen holds `listLines` market data lines of the login, and what a person places in it comes with client 0
        /// (`placeByPerson`).
        case tws(listLines: Int)
    }

    /// What goes wrong when a request arrives.
    public enum Interruption: Sendable, Equatable {
        /// It gets no answer, and has no effect.
        case silence
        /// The connection closes, and the request has no effect.
        case hangUp
        /// The Gateway does what it was asked, and the connection closes before the client hears of it.
        case hangUpUnheard
    }

    /// One request as it arrived, decoded by the mock's own dictionary.
    public struct Received: Sendable {
        public let session: Int
        public let clientId: Int?
        public let at: Date
        public let message: WireMessage
    }

    struct QuoteLine {
        /// The instrument, or for a combination its legs.
        let conId: Int
        var legs: [(conId: Int, ratio: Int, isBuy: Bool)] = []
        let venue: String
        let extras: Set<Int>
        let providers: [String]
        /// `mdoff`: news without quotes.
        let isNewsOnly: Bool
        let isDelayed: Bool
        /// Set after an `A250` outage: this old line carries only mark price (`37`) and shortable shares (`89`).
        var carriesOnlyStanding = false
    }

    struct DepthLine {
        let conId: Int
        let rows: Int
        let isSmart: Bool
        var hasStarted = false
        /// What the client has on its screen.
        var bids: [BookRow] = []
        var asks: [BookRow] = []
    }

    /// One row of an order book.
    public struct BookRow: Sendable, Hashable {
        public var price: Double
        public var size: Decimal
        public var venue: String

        public init(_ price: Double, _ size: Decimal, _ venue: String) {
            self.price = price
            self.size = size
            self.venue = venue
        }
    }

    struct TapeLine { let conId: Int; let kind: String; let ignoresSize: Bool; var isMute = false }
    struct BarLine { let conId: Int; let size: WireHistory.Size; let formatDate: Int; let show: String; var running: WireBar?; var isRegularOnly = false; var venue = "SMART" }
    struct FiveSecondLine { let conId: Int; let show: String }
    struct ScanLine { let subscription: WireMessage }

    /// One connection and everything its client follows.
    struct Session {
        let id: Int
        let transport: MockTransport
        /// The client's own end, to break it from outside.
        let peer: MockTransport
        var inbox = WireInbox()
        var version = 0
        var clientId: Int?
        var marketDataType = 1
        var quotes: [Int: QuoteLine] = [:]
        var depths: [Int: DepthLine] = [:]
        /// Depth lines cancelled before they began: they go on, and their place stays taken.
        var lostDepths: Set<Int> = []
        var tapes: [Int: TapeLine] = [:]
        var bars: [Int: BarLine] = [:]
        var fiveSeconds: [Int: FiveSecondLine] = [:]
        var scans: [Int: ScanLine] = [:]
        var followsPositions = false
        var positionGroups: Set<Int> = []
        var followsAccount = false
        var summaries: [Int: [String]] = [:]
        var accountGroups: Set<Int> = []
        var profits: Set<Int> = []
        var singleProfits: [Int: Int] = [:]
        /// The last message of each of them.
        var toldProfits: [Int: WireMessage] = [:]
        var followsBulletins = false
        var messageTimes: [Date] = []
        var lastSearch: Date?
    }

    public nonisolated let clock: any KeelClock
    public nonisolated let serverVersion: Int
    public var timing: Timing
    public var limits: Limits
    public var slicing = Slicing.whole
    /// Whether the exchange EARLY has a history; 162 when not.
    var answersEarlyHistory = true
    var lostCandles: DateInterval?
    /// Whether every question for history fails, as after 2105.
    var isHistoryLost = false
    /// Whose history another session of the login has: 162 with its address (`A218`).
    var historyTaken: (@Sendable (String) -> Bool)?
    /// Whether no question for history gets any answer, as after a 1102 that names the farm as missing (`A110`).
    var isHistoryMute = false
    /// Whether the lists of open orders do not come, and what has not traded today (`A116`).
    var holdsBackOrders = false
    /// Whether `reqCompletedOrders` stays silent, or answers after a delay (`A237`).
    var holdsBackFinishedOrders = false
    var finishedOrdersDelay: TimeInterval = 0
    var waitingForFinishedOrders: Set<Int> = []
    /// Whether `reqExecutions` stays silent, or answers after a delay (`A237`).
    var holdsBackFills = false
    var fillsDelay: TimeInterval = 0
    var waitingForFills: [(session: Int, reqId: Int, filter: WireMessage?)] = []
    /// In how many messages the prints of before come when a tape is opened; none of them with 0.
    var partsOfEarlierPrints = 1
    var untraded: Set<Int> = []
    /// A market that goes on by itself (`MockGateway+Living.swift`); `nil` in every test that says itself what is traded.
    var living: LivingMarket?
    /// When the message came in that is being answered, where it had to wait for others (`readerWithTimes`).
    var arrival: Date?
    var heardAt: Date { arrival ?? clock.now }
    public var welcome = Welcome.usual
    /// IB Gateway, or TWS beside it (`A201`).
    public internal(set) var program = Program.gateway
    /// The market data lines that the program itself holds for its own list.
    var linesOfItsOwn: Int { if case .tws(let lines) = program { lines } else { 0 } }

    /// The market and the account as they are now.
    public internal(set) var market: WireScenario
    /// Orders, fills and positions as they are now.
    public internal(set) var book: WireOrderBookEngine
    /// Every request since the start, oldest first.
    public internal(set) var requests: [Received] = []
    /// What the client wrote that does not fit the protocol, and answers the mock could not write. A test ends with this empty.
    public internal(set) var wireFaults: [String] = []
    /// The length of the longest message written so far, its four bytes of length included.
    public private(set) var longestFrame = 0
    /// Exercises and lapses the client asked for. A real answer to them is not recorded, so the mock only keeps them.
    public internal(set) var exercises: [WireMessage] = []

    var sessions: [Int: Session] = [:]
    var books: [Int: (bids: [BookRow], asks: [BookRow])] = [:]
    var historyTimes: [(at: Date, key: String, target: String, weight: Int)] = []
    var isServerLost = false
    /// What a script did to orders while IB's servers were away: it is told when they are back.
    var untold: [WireOrderBookEngine.Effect] = []
    var isPriceFarmLost = false
    var isHung = false
    var holdsBackProfit = false
    var hasCompetitor = false
    var scripted: [(name: String, code: Int, text: String)] = []
    struct QuietOrder: Hashable { let clientId: Int, orderId: Int }
    /// The orders of which nobody is told, except by a list that he asks for.
    var quietOrders: Set<QuietOrder> = []
    var losesNextAnswer = false
    var takenClientIds: Set<Int> = []
    /// The list of accounts as a test wrote it, with its commas.
    var rawAccountsList: String?
    var bonds: [Int: WireMessage] = [:]
    private var interruptions: [(name: String, kind: Interruption)] = []
    /// What a new connection meets: `nil` when the Gateway answers.
    var connectionError: IBTransportError?
    /// Until when the Gateway is away for its restart.
    private var awayUntil: Date?

    private var outbox: [(session: Int, frame: [UInt8])] = []
    private var unanswered: [(session: Int, message: WireMessage)] = []
    private var readers: [Int: Task<Void, Never>] = [:]
    private var nextSession = 1
    private var waiters: [(id: Int, name: String, count: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private var nextWaiter = 1
    private var timers: [(due: Date, number: Int, action: Action)] = []
    private var sleepers: [Int: Task<Void, Never>] = [:]
    private var nextTimer = 1

    enum Action {
        case book(WireOrderBookEngine.Step)
        case startDepth(session: Int, reqId: Int)
        case endSnapshot(session: Int, reqId: Int)
        case commission(WireFill)
        case option(session: Int, request: WireMessage)
        case restOfExpiration(session: Int, request: WireMessage)
        case finishedOrders(session: Int)
        case executions(session: Int, reqId: Int, filter: WireMessage?)
    }

    /// Until when the questions about the options of a stock hang, by its symbol.
    var optionsHangUntil: [String: Date] = [:]
    /// Quotes of options that were asked for and have not begun, and lines that wait for the farm, by session and number.
    var quotesToCome: Set<[Int]> = []
    var quotesWithoutFarm: Set<[Int]> = []

    public init(
        _ scenario: WireScenario, serverVersion: Int = 228, clock: any KeelClock, timing: Timing = .immediate, limits: Limits = Limits()
    ) {
        market = scenario
        book = WireOrderBookEngine(scenario)
        self.serverVersion = serverVersion
        self.clock = clock
        self.timing = timing
        self.limits = limits
    }

    // MARK: - Connections

    /// Gives a client a new connection each time it asks for one.
    public nonisolated var transportFactory: @Sendable () async throws -> any IBTransport {
        { [self] in try await openTransport() }
    }

    /// The client's end of a new connection. Throws while the Gateway is down.
    public func openTransport() throws -> MockTransport {
        if let connectionError { throw connectionError }
        if let awayUntil, clock.now < awayUntil { throw IBTransportError.connectionRefused("The mock gateway is restarting.") }
        let pair = MockTransport.makePair()
        let id = nextSession
        nextSession += 1
        sessions[id] = Session(id: id, transport: pair.server, peer: pair.client)
        let server = pair.server
        if living != nil {
            readers[id] = readerWithTimes(server, of: id)
            return pair.client
        }
        readers[id] = Task { [weak self] in
            while let chunk = try? await server.receive() {
                guard let self else { return }
                await received(chunk, from: id)
            }
            await self?.clientLeft(id)
        }
        return pair.client
    }

    /// Everything that clients still follow, by kind and request number (`quotes 9001`, `positions`): what a client that cleans up
    /// after itself has given back is not in it.
    public var openLines: [String] {
        sessions.sorted { $0.key < $1.key }.flatMap { _, session -> [String] in
            let numbered: [(String, [Int])] = [
                ("quotes", Array(session.quotes.keys)), ("depth", Array(session.depths.keys) + session.lostDepths),
                ("tape", Array(session.tapes.keys)), ("bars", Array(session.bars.keys)), ("five seconds", Array(session.fiveSeconds.keys)),
                ("scan", Array(session.scans.keys)), ("position group", Array(session.positionGroups)),
                ("summary", Array(session.summaries.keys)), ("account group", Array(session.accountGroups)),
                ("profit", Array(session.profits)), ("single profit", Array(session.singleProfits.keys))
            ]
            let single = [("positions", session.followsPositions), ("account", session.followsAccount), ("bulletins", session.followsBulletins)]
            return numbered.flatMap { kind, ids in ids.sorted().map { "\(kind) \($0)" } } + single.filter(\.1).map(\.0)
        }
    }

    /// How many clients are connected and have said who they are.
    public var connectedClients: [Int] { sessions.values.compactMap(\.clientId).sorted() }

    func clientLeft(_ id: Int) {
        sessions[id] = nil
        readers[id] = nil
        waitingForFinishedOrders.remove(id)
        waitingForFills.removeAll { $0.session == id }
    }

    /// Ends a connection after what was said last.
    func close(_ id: Int) {
        flush()
        sessions[id]?.transport.closeNow()
        sessions[id] = nil
        waitingForFinishedOrders.remove(id)
        waitingForFills.removeAll { $0.session == id }
    }

    /// Ends all connections, timers and waiting calls. Call it at the end of a test: nothing is left behind.
    public func shutDown() {
        connectionError = .connectionRefused("The mock gateway was shut down.")
        for id in sessions.keys.sorted() { close(id) }
        for sleeper in sleepers.values { sleeper.cancel() }
        sleepers = [:]
        timers = []
        let waiting = waiters
        waiters = []
        for waiter in waiting { waiter.continuation.resume() }
    }

    // MARK: - Reading

    func received(_ chunk: Data, from id: Int, at arrival: Date? = nil) {
        self.arrival = arrival
        defer { self.arrival = nil }
        performDue()
        sessions[id]?.inbox.append(chunk)
        while let item = sessions[id]?.inbox.next() {
            switch item {
            case .greeting(let lowest, let highest):
                greeted(id, lowest: lowest, highest: highest)
            case .payload(let payload):
                guard let session = sessions[id],
                      let message = WireCoder.request(payload, serverVersion: session.version, faults: &wireFaults) else { continue }
                take(message, from: id)
            case .broken(let reason):
                wireFaults.append(reason)
                close(id)
            }
        }
        flush()
        wakeWaiters()
    }

    private func take(_ message: WireMessage, from id: Int) {
        let now = heardAt
        requests.append(Received(session: id, clientId: sessions[id]?.clientId, at: now, message: message))
        if isHung {
            unanswered.append((id, message))
            return
        }
        if let place = interruptions.firstIndex(where: { $0.name == message.name }) {
            interrupt(interruptions.remove(at: place).kind, message, from: id)
            return
        }
        sessions[id]?.messageTimes.removeAll { now.timeIntervalSince($0) >= 1 }
        sessions[id]?.messageTimes.append(now)
        if let count = sessions[id]?.messageTimes.count, count > limits.messagesPerSecond {
            sessions[id]?.messageTimes.removeLast()
            refuse(id, -1, 100, "Max rate of messages per second has been exceeded:max=\(limits.messagesPerSecond) rec=\(count) (1)")
            return
        }
        answer(message, to: id)
    }

    private func interrupt(_ kind: Interruption, _ message: WireMessage, from id: Int) {
        switch kind {
        case .silence: break
        case .hangUp: close(id)
        case .hangUpUnheard:
            flush()
            answer(message, to: id)
            outbox.removeAll { $0.session == id }
            close(id)
        }
    }

    /// Requests of one name, oldest first.
    public func requests(named name: String) -> [WireMessage] {
        requests.filter { $0.message.name == name }.map(\.message)
    }

    /// Waits until the client has sent `count` requests of this name since the start and the Gateway has answered them. Returns
    /// the last of them, `nil` when the gateway was shut down or the waiting task was cancelled before.
    @discardableResult
    public func waitForRequest(_ name: String, count: Int = 1) async -> WireMessage? {
        if requests(named: name).count < count, !Task.isCancelled {
            let id = nextWaiter
            nextWaiter += 1
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiters.append((id, name, count, $0)) }
            } onCancel: {
                Task { await self.stopWaiting(id) }
            }
        }
        return requests(named: name).dropFirst(count - 1).first
    }

    private func stopWaiting(_ id: Int) {
        guard let place = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: place).continuation.resume()
    }

    private func wakeWaiters() {
        guard !waiters.isEmpty else { return }
        let ready = waiters.filter { waiter in requests.count { $0.message.name == waiter.name } >= waiter.count }
        waiters.removeAll { waiter in requests.count { $0.message.name == waiter.name } >= waiter.count }
        for waiter in ready { waiter.continuation.resume() }
    }

    // MARK: - Writing

    func send(_ message: WireMessage, to id: Int) {
        guard let session = sessions[id], let payload = WireCoder.payload(message, serverVersion: session.version, faults: &wireFaults)
        else { return }
        let frame = WireCoder.frame(payload)
        longestFrame = max(longestFrame, frame.count)
        outbox.append((id, frame))
    }

    func refuse(_ id: Int, _ reqId: Int, _ code: Int, _ text: String) {
        living?.note(code, text, of: reqId, at: clock.now)
        send(WireMessage("ErrorMessage", [
            "id": reqId, "errorTime": Int(clock.now.timeIntervalSince1970 * 1_000), "errorCode": code, "errorMsg": text
        ]), to: id)
    }

    /// Writes what was said in this turn, in order.
    func flush() {
        // One that hangs says nothing, whatever happens to the market.
        guard !isHung else { return }
        let waiting = outbox
        outbox = []
        for id in Set(waiting.map(\.session)).sorted() {
            let frames = waiting.filter { $0.session == id }.map(\.frame)
            try? sessions[id]?.transport.sendNow(sliced(frames).map { Data($0) })
        }
    }

    private func sliced(_ frames: [[UInt8]]) -> [[UInt8]] {
        switch slicing {
        case .whole:
            return frames
        case .joined:
            return [Array(frames.joined())]
        case .pieces(let size):
            let all = Array(frames.joined())
            return stride(from: 0, to: all.count, by: max(1, size)).map { Array(all[$0..<min($0 + max(1, size), all.count)]) }
        case .cut(let place):
            return frames.flatMap { frame in
                place > 0 && place < frame.count ? [Array(frame[..<place]), Array(frame[place...])] : [frame]
            }
        }
    }

    // MARK: - Handshake

    private func greeted(_ id: Int, lowest: Int, highest: Int) {
        guard welcome != .mute else { return }
        let version = min(highest, serverVersion)
        guard version >= lowest else {
            // Too old for this client: a real Gateway just hangs up.
            close(id)
            return
        }
        sessions[id]?.version = version
        // The time comes in the zone of the computer the Gateway runs on, with its long name.
        let time = WireTime.text(clock.now, "yyyyMMdd HH:mm:ss", "US/Eastern")
        outbox.append((id, WireCoder.frame(Array("\(version)\0\(time) Eastern Standard Time\0".utf8))))
    }

    /// The answer to `StartApiRequest`.
    func start(_ clientId: Int, on id: Int) {
        if takenClientIds.contains(clientId) || sessions.values.contains(where: { $0.id != id && $0.clientId == clientId }) {
            refuse(id, -1, 326, "Unable to connect as the client id is already in use. Retry with a unique client id.")
            close(id)
            return
        }
        sessions[id]?.clientId = clientId
        let accounts = WireMessage("ManagedAccounts", ["accountsList": accountsList])
        let order = WireMessage("NextValidId", ["orderId": nextOrderId(for: clientId)])
        switch welcome {
        case .mute, .silent:
            return
        case .usual:
            send(accounts, to: id)
            send(order, to: id)
        case .accountsLast:
            send(order, to: id)
            sendOwnOrders(to: id)
            send(accounts, to: id)
        case .accountsOnRequest:
            send(order, to: id)
        }
        if welcome != .accountsLast { sendOwnOrders(to: id) }
        if isServerLost {
            // A client that connects during an outage never hears of 1100.
            refuse(id, -1, 2110, "Connectivity between Trader Workstation and server is broken. It will be restored automatically.")
            return
        }
        for message in market.farmMessages { refuse(id, -1, message.code, message.text) }
    }

    /// The next free order number of a client.
    func nextOrderId(for clientId: Int) -> Int {
        let known = (book.working + book.finished).filter { $0.clientId == clientId }.compactMap(\.orderId)
        return max(market.nextOrderId, (known.max() ?? 0) + 1, (book.lastNumbers[clientId] ?? 0) + 1)
    }

    // MARK: - Time

    /// Does something after a pause, or at once when there is none.
    func later(_ seconds: Double, _ action: Action) {
        guard seconds > 0 else {
            perform(action)
            return
        }
        let number = nextTimer
        nextTimer += 1
        let due = clock.now.addingTimeInterval(seconds)
        timers.append((due, number, action))
        // The deadline is fixed now: a clock that is moved before this task runs is not missed.
        sleepers[number] = Task { [weak self, clock] in
            guard (try? await clock.sleep(until: due)) != nil else { return }
            await self?.runDue(number)
        }
    }

    private func runDue(_ number: Int) {
        sleepers[number] = nil
        performDue()
        flush()
    }

    /// Does everything whose pause is over. Whatever happens next comes after it, so a test that moves the clock and then asks
    /// something gets the answers in the order of time.
    func performDue() {
        let now = clock.now
        let due = timers.filter { $0.due <= now }.sorted { ($0.due, $0.number) < ($1.due, $1.number) }
        timers.removeAll { $0.due <= now }
        for timer in due { perform(timer.action) }
    }

    private func perform(_ action: Action) {
        switch action {
        case .book(let step):
            carryOut(book.take(step, in: market, at: clock.now))
        case .startDepth(let session, let reqId):
            startDepth(reqId, on: session)
        case .endSnapshot(let session, let reqId):
            if sessions[session] != nil { send(WireMessage("TickSnapshotEnd", ["reqId": reqId]), to: session) }
        case .commission(let fill):
            tellCommission(fill)
        case .option(let session, let request):
            let isQuote = request.name == "MarketDataRequest"
            guard sessions[session] != nil, !isQuote || quotesToCome.remove([session, request.integer("reqId") ?? 0]) != nil else { return }
            answerAtOnce(request, to: session)
        case .restOfExpiration(let session, let request):
            if sessions[session] != nil { contractDetails(request, request.integer("reqId") ?? 0, on: session, from: Self.contractsBeforeItHangs) }
        case .finishedOrders(let session):
            if sessions[session] != nil, !holdsBackFinishedOrders { sendFinishedOrders(to: session, isDelayed: true) }
        case .executions(let session, let reqId, let filter):
            if sessions[session] != nil, !holdsBackFills { sendExecutions(filter, reqId, to: session, isDelayed: true) }
        }
    }

    // MARK: - Faults

    /// The Gateway loses IB's servers (1100). Until `restoreServer` it answers only what it knows by itself, and a client that
    /// connects hears 2110.
    public func loseServer() {
        isServerLost = true
        for id in sessions.keys.sorted() {
            refuse(id, -1, 1100, "Connectivity between IBKR and Trader Workstation has been lost.")
        }
        flush()
    }

    /// Drops buffered order/fill pushes accumulated while IBKR servers were away, keeping position updates (`A240`).
    /// Models an outage where Gateway missed live status pushes and only `reqAllOpenOrders`/`reqExecutions`/`reqCompletedOrders` remain.
    public func discardUntoldOrderUpdates() {
        untold.removeAll { effect in
            switch effect {
            case .order, .status, .execution, .commission, .error: true
            case .preview, .position, .later: false
            }
        }
    }

    /// The servers are back: 1102 when the market data lines went through it, 1101 when they are gone and must be asked for again.
    ///
    /// `withoutHistory`: the text names the farm of the history as missing, as the real Gateway did on 2026-12-24. Until `setHistoryFarm`
    /// brings it back no question for history is answered, and nothing comes over a running series.
    ///
    /// `tellsLines`: whether a line that was kept says once where it stands. Without it, it is silent until something moves.
    public func restoreServer(keepingData: Bool, withoutHistory: Bool = false, tellsLines: Bool = true) {
        isServerLost = false
        if withoutHistory { losesHistory() }
        let farms = Self.namesOfFarms(withoutHistory: withoutHistory)
        for id in sessions.keys.sorted() {
            if keepingData {
                refuse(id, -1, 1102, "Connectivity between IBKR and Trader Workstation has been restored - data maintained.\(farms)")
                if tellsLines { tellWhatStands(to: id) }
            } else {
                sessions[id]?.quotes = [:]
                sessions[id]?.depths = [:]
                sessions[id]?.lostDepths = []
                sessions[id]?.tapes = [:]
                sessions[id]?.bars = [:]
                sessions[id]?.fiveSeconds = [:]
                sessions[id]?.scans = [:]
                refuse(id, -1, 1101, "Connectivity between IBKR and Trader Workstation has been restored - data lost.\(farms)")
            }
            for message in market.farmMessages where message.code == 2104 { refuse(id, -1, message.code, message.text) }
        }
        carryOut(untold)
        untold = []
        timePassed()
    }

    /// Marks every currently open quote line so it carries only mark price (`37`) and shortable shares (`89`), while any line asked for
    /// anew is alive (`A250`). With `sendStanding`, sends each open line's standing figures once (no bid, ask, last or size).
    public func silenceOpenQuotes(sendStanding: Bool = false) {
        for id in sessions.keys.sorted() {
            guard let quotes = sessions[id]?.quotes else { continue }
            for (reqId, var line) in quotes.sorted(by: { $0.key < $1.key }) {
                line.carriesOnlyStanding = true
                sessions[id]?.quotes[reqId] = line
                if sendStanding { sendStandingFigures(reqId, line, to: id) }
            }
        }
        flush()
    }

    /// Plays the `A250` outage: `1100`, price farms break (`2103`) and come back (`2119`, `2104`) before `1102` ("data maintained"),
    /// every open line gets its standing figures again (no bid, ask, last or size), and from then on those old lines carry only mark
    /// price (`37`) and shortable shares (`89`) while a line asked for anew is alive.
    public func outageWithSilentOldLines(withoutHistory: Bool = false) {
        loseServer()
        for place in market.farmMessages.indices where market.farmMessages[place].code == 2_104 {
            let name = market.farmMessages[place].text.split(separator: ":").last.map(String.init) ?? "usfarm"
            let broken = (2_103, "Market data farm connection is broken:\(name)")
            market.farmMessages[place] = broken
            notify(broken.0, broken.1)
        }
        notify(2_119, "Market data farm is connecting:usfarm")
        for place in market.farmMessages.indices where market.farmMessages[place].code == 2_103 {
            let name = market.farmMessages[place].text.split(separator: ":").last.map(String.init) ?? "usfarm"
            let ok = (2_104, "Market data farm connection is OK:\(name)")
            market.farmMessages[place] = ok
            notify(ok.0, ok.1)
        }
        silenceOpenQuotes(sendStanding: true)
        isServerLost = false
        if withoutHistory { losesHistory() }
        let farms = Self.namesOfFarms(withoutHistory: withoutHistory)
        for id in sessions.keys.sorted() {
            refuse(id, -1, 1102, "Connectivity between IBKR and Trader Workstation has been restored - data maintained.\(farms)")
        }
        carryOut(untold)
        untold = []
        timePassed()
        flush()
    }

    /// A line that was kept says once where its instrument stands now, a pause of its trading included: nobody asks for it again.
    private func tellWhatStands(to id: Int) {
        guard !hasCompetitor, !isPriceFarmLost else { return }
        for (reqId, line) in (sessions[id]?.quotes ?? [:]).sorted(by: { $0.key < $1.key }) where !line.carriesOnlyStanding {
            sendQuote(reqId, line, to: id, parts: [.book, .trade])
        }
    }

    /// The nightly restart: every connection closes, new ones are refused until `timing.restart` is over, and finished orders have
    /// lost the numbers their clients gave them.
    public func restart() {
        performDue()
        for id in sessions.keys.sorted() { close(id) }
        book.restart()
        awayUntil = clock.now.addingTimeInterval(timing.restart)
    }

    /// Somebody signs in to another account in the Gateway: every connection ends, and the next one finds that account.
    public func signIn(to scenario: WireScenario) {
        for id in sessions.keys.sorted() { close(id) }
        market = scenario
        book = WireOrderBookEngine(scenario)
    }

    /// The numbers as `managedAccounts` gives them.
    var accountsList: String { rawAccountsList ?? ([market.accountId] + market.cashAccounts.map(\.number)).joined(separator: ",") }

    /// The user changed the port in the Gateway: 1300, then every connection closes. `port` is only text in the message.
    public func changePort(to port: Int) {
        for id in sessions.keys.sorted() {
            refuse(id, -1, 1300, "TWS socket port has been reset and this connection is being dropped. "
                + "Please reconnect on the new port - \(port)")
            close(id)
        }
    }

    /// Every connection ends without a word, as when the Gateway quits or the network breaks.
    public func dropConnections() {
        for id in sessions.keys.sorted() { close(id) }
    }

    /// New connections fail with this error until `nil`. `.connectionRefused` is a Gateway that is not running.
    public func failConnections(with error: IBTransportError?) {
        connectionError = error
    }

    /// Every connection breaks in the middle of reading (504 in IB's list: not connected).
    public func breakConnections(with error: IBTransportError) {
        for session in sessions.values { session.peer.failReceive(with: error) }
    }

    /// The Gateway hangs: its connections stay open and nothing is answered. `resume` answers what came in the meantime.
    public func hang() {
        isHung = true
    }

    public func resume() {
        isHung = false
        let waiting = unanswered
        unanswered = []
        for (id, message) in waiting where sessions[id] != nil { answer(message, to: id) }
        flush()
    }

    /// The profit of the account (`PnL`) does not come, as in the moment after the start, until this is taken back. That of each position does.
    public func holdBackProfit(_ isHeld: Bool) {
        holdsBackProfit = isHeld
        if !isHeld { tellProfits() }
        flush()
    }

    /// Who asks for the open orders hears nothing until this is taken back; then the list comes late (`A116`).
    public func holdBackOrders(_ isHeld: Bool) {
        holdsBackOrders = isHeld
        if !isHeld { for id in sessions.keys.sorted() { sendAllOrders(to: id) } }
        flush()
    }

    /// Who asks for finished orders (`reqCompletedOrders`) hears nothing while `isHeld` is true (`A237`).
    /// When released with `answerWaiting: true`, sessions that asked while held get the list at once; with `false`, only new requests are answered.
    public func holdBackFinishedOrders(_ isHeld: Bool, answerWaiting: Bool = true) {
        holdsBackFinishedOrders = isHeld
        guard !isHeld else { return }
        let waiting = waitingForFinishedOrders.sorted()
        waitingForFinishedOrders.removeAll()
        if answerWaiting {
            for id in waiting where sessions[id] != nil { sendFinishedOrders(to: id, isDelayed: true) }
        }
        flush()
    }

    /// Answers `reqCompletedOrders` after `seconds` of the clock (`0` answers immediately; `A237`).
    public func delayFinishedOrders(by seconds: TimeInterval) {
        finishedOrdersDelay = max(0, seconds)
    }

    /// Who asks for fills (`reqExecutions`) hears nothing while `isHeld` is true (`A237`).
    public func holdBackFills(_ isHeld: Bool, answerWaiting: Bool = true) {
        holdsBackFills = isHeld
        guard !isHeld else { return }
        let waiting = waitingForFills
        waitingForFills.removeAll()
        if answerWaiting {
            for item in waiting where sessions[item.session] != nil { sendExecutions(item.filter, item.reqId, to: item.session, isDelayed: true) }
        }
        flush()
    }

    /// Answers `reqExecutions` after `seconds` of the clock (`0` answers immediately; `A237`).
    public func delayFills(by seconds: TimeInterval) {
        fillsDelay = max(0, seconds)
    }

    public func setPartsOfEarlierPrints(_ count: Int) { partsOfEarlierPrints = count }

    /// The instrument has not traded today: no last price, bid and ask -1, no volume, only the close (`GATEWAY-FACTS.md`, `PINK`). It
    /// holds for the next line that is opened.
    public func leaveUntraded(_ symbol: String) -> Bool {
        guard let instrument = market.instrument(symbol) else { return false }
        untraded.insert(instrument.id)
        return true
    }

    /// The real Gateway says 10197 also of one request alone, while every other line goes on: of a line whose contract has no prices, and
    /// (`nil`) of a one-time quote or a line that was given up before its first price.
    public func stopQuote(_ symbol: String?) {
        let text = "No market data during competing live session"
        let conId = symbol.flatMap { market.instrument($0)?.id }
        for id in sessions.keys.sorted() {
            guard symbol != nil else { refuse(id, 999_999_999, 10197, text); continue }
            for (reqId, line) in (sessions[id]?.quotes ?? [:]).sorted(by: { $0.key < $1.key }) where line.conId == conId {
                refuse(id, reqId, 10197, text)
            }
        }
        flush()
    }

    /// Another session of the login takes the market data (10197): the lines stay, their data stops until the other one leaves.
    public func compete(_ isCompeting: Bool) {
        hasCompetitor = isCompeting
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.quotes ?? [:]).sorted(by: { $0.key < $1.key }) {
                if isCompeting {
                    refuse(id, reqId, 10197, "No market data during competing live session")
                } else {
                    sendQuote(reqId, line, to: id, parts: QuotePart.all)
                }
            }
            if !isCompeting { for reqId in (sessions[id]?.depths ?? [:]).keys.sorted() { refreshDepth(reqId, on: id) } }
        }
        flush()
    }

    /// Another session of the login takes the history: every question for candles is refused and running series end, of all symbols or of these.
    /// `nil` gives it back.
    public func takeHistory(of symbols: Set<String>?, all: Bool = false) {
        guard all || symbols != nil else { return historyTaken = nil }
        historyTaken = { all || symbols?.contains($0) == true }
        for id in sessions.keys.sorted() {
            for (reqId, line) in (sessions[id]?.bars ?? [:]).sorted(by: { $0.key < $1.key }) {
                guard let symbol = market.instrument(line.conId)?.symbol, historyTaken?(symbol) == true else { continue }
                sessions[id]?.bars[reqId] = nil
                refuse(id, reqId, 162, Self.historyTakenText)
            }
        }
        flush()
    }

    static let historyTakenText =
        "Historical Market Data Service error message:Trading TWS session is connected from a different IP address"

    /// Bytes that are no message: a frame whose length is impossible (507 in IB's list: bad message length).
    public func sendBrokenFrame() {
        for session in sessions.values { try? session.transport.sendNow([Data([0x7F, 0xFF, 0xFF, 0xFF, 0x00])]) }
    }

    /// Sends any message to every client, or to one: for forms the mock has no method for.
    public func say(_ message: WireMessage, toClient clientId: Int? = nil) {
        for session in sessions.values.sorted(by: { $0.id < $1.id }) where clientId == nil || session.clientId == clientId {
            send(message, to: session.id)
        }
        flush()
    }

    /// Sends an error or a notice to every client. `id` is the request it belongs to, -1 for the whole session.
    public func notify(_ code: Int, _ text: String, id reqId: Int = -1) {
        for id in sessions.keys.sorted() { refuse(id, reqId, code, text) }
        flush()
    }

    /// The next request with this name is refused with this error instead of being answered.
    public func refuseNext(_ name: String, code: Int, text: String) {
        scripted.append((name, code, text))
    }

    /// The next new order arrives and works, and its client is not told: neither now nor when it fills. A list that he asks for has it.
    public func loseNextAnswer() { losesNextAnswer = true }

    /// What was kept quiet is told now: the orders as they stand.
    public func tellLostAnswers() {
        let quiet = quietOrders
        (quietOrders, losesNextAnswer) = ([], false)
        for booked in book.working + book.finished {
            guard let clientId = booked.clientId, let orderId = booked.orderId,
                  quiet.contains(QuietOrder(clientId: clientId, orderId: orderId)) else { continue }
            carryOut([.order(booked)])
        }
        flush()
    }

    /// The next cancel is refused with this code: 135 and 10147 (IBKR does not know the order), 10148 (it has ended), 161, or 202, which
    /// is no refusal but IBKR's word for a cancelled order, here with the order still at work.
    public func refuseNextCancel(code: Int, text: String) { refuseNext("CancelOrderRequest", code: code, text: text) }

    /// The next request with this name meets this instead of an answer.
    public func interruptNext(_ name: String, _ kind: Interruption) {
        interruptions.append((name, kind))
    }

    public func setTiming(_ timing: Timing) { self.timing = timing }
    public func setLimits(_ limits: Limits) { self.limits = limits }
    public func setSlicing(_ slicing: Slicing) { self.slicing = slicing }
    public func setWelcome(_ welcome: Welcome) { self.welcome = welcome }
    /// Answers as IB Gateway or as TWS from now on; for TWS also when its list grows or shrinks (`A201`).
    public func setProgram(_ program: Program) { self.program = program }
    public func setEarlyHistory(isAnswering: Bool) { answersEarlyHistory = isAnswering }
    /// History without the candles that begin in this time, as IB sends it now and then.
    public func loseCandles(_ time: DateInterval?) { lostCandles = time }
    /// What `managedAccounts` names from now on, letter by letter; `nil` for the accounts of the scenario.
    public func setAccountsList(_ raw: String?) { rawAccountsList = raw }
    /// The Gateway names other accounts while its clients are connected.
    public func nameAccounts(_ raw: String) {
        rawAccountsList = raw
        say(WireMessage("ManagedAccounts", ["accountsList": raw]))
    }
    /// Client numbers other programs use at this Gateway: connecting with one gives 326.
    public func setTakenClientIds(_ ids: Set<Int>) { takenClientIds = ids }
}
