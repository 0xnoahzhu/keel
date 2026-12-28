import Foundation
import Testing
import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// TWS beside IB Gateway (`A201`): both answer the same interface, and Keel does not know which one does. The four usual ports are read
/// from the text of Settings: a test opens no port at all, it hands the number to the mock transport as a word.
@Suite("A201: TWS beside IB Gateway", .timeLimit(.minutes(3)))
struct TWSBesideGatewayIBA201Tests {
    /// The ports as Settings names them: TWS paper and live, IB Gateway paper and live.
    private static var usualPorts: [Int] {
        Localizer.english.string("settings.gateway.port.help").split { !$0.isNumber }.compactMap { Int($0) }
    }

    private static func names(_ gateway: MockGateway) async -> [String] {
        await gateway.requests.map(\.message.name)
    }

    @Test("Settings names four ports, and a connection to each of them behaves alike: live or paper comes from the account number alone")
    func everyPortAlike() async throws {
        let ports = Self.usualPorts
        #expect(ports.count == 4 && Set(ports).count == 4, "\(ports)")
        var heard: [[String]] = []
        for port in ports {
            let paper = try await BrokerRig.connected(configure: { $0.port = port })
            #expect(await paper.broker.gatewayInfo().port == port)
            guard case .connected(let account, let mode, _, _, _) = await paper.broker.connectionState() else {
                Issue.record("Port \(port): not connected")
                await paper.end()
                continue
            }
            #expect(mode == .paper && account.text == "DU0000000", "Port \(port)")
            // The settings and the profit of each position are asked for beside the load.
            let held = await paper.broker.positions().count
            try await paper.until("port \(port): every question is out") {
                let names = await Self.names(paper.gateway)
                return names.contains("ConfigRequest") && held > 0 && names.count { $0 == "PnLSingleRequest" } == held
            }
            heard.append(await Self.names(paper.gateway).sorted())
            await paper.end()

            // A live login on the same port is live: the number says it, not the port. Only tests let one in.
            var scenario = WireScenarioBuilder.paperDay()
            scenario.accountId = "U1234567"
            let live = await BrokerRig(scenario, configure: { $0.port = port }, configureClient: { $0.admitsLiveAccounts = true })
            try await live.broker.connect()
            guard case .connected(_, let liveMode, _, _, _) = await live.broker.connectionState() else {
                Issue.record("Port \(port): the live login did not connect")
                await live.end()
                continue
            }
            #expect(liveMode == .live, "Port \(port)")
            await live.end()

            // And without the exception of the tests no live login gets in, on any port.
            let refused = await BrokerRig(scenario, configure: { $0.port = port })
            await #expect(throws: BrokerError.gatewayProblem(.notPaper)) { try await refused.broker.connect() }
            await refused.end()
        }
        #expect(Set(heard).count == 1, "The same questions on every port: \(heard)")
    }

    @Test("TWS gives no settings of IB Gateway: the connection does not wait for them, and the restart is not known")
    func noSettingsOfTheGateway() async throws {
        let rig = await BrokerRig(configure: { $0.loadSeconds = 600 })
        await rig.gateway.setProgram(.tws(listLines: 0))
        let start = rig.clock.now
        try await rig.broker.connect()
        let took = rig.clock.now.timeIntervalSince(start)
        #expect(took < 300, "The load waited \(took) s for an answer that TWS never gives.")
        #expect(await rig.gateway.requests(named: "ConfigRequest").count == 1)
        let info = await rig.broker.gatewayInfo()
        #expect(info.nightlyRestartMinuteET == nil && info.nightlyRestartLabel == nil)
        #expect(!info.gatewayVersionLabel.contains("Gateway") && !info.gatewayVersionLabel.contains("TWS"), "\(info.gatewayVersionLabel)")
        await rig.end()

        // IB Gateway gives them, as before.
        let gateway = try await BrokerRig.connected()
        try await gateway.until("the settings came") { await gateway.broker.gatewayInfo().nightlyRestartMinuteET != nil }
        await gateway.end()
    }

    @Test("An order that a person places at TWS comes with client 0 and stands as one of another program")
    func ordersOfThePerson() async throws {
        let rig = await BrokerRig()
        await rig.gateway.setProgram(.tws(listLines: 0))
        let placed = Int(try #require(await rig.gateway.placeByPerson("AAPL", "BUY", 1, limit: 200)))
        try await rig.broker.connect()
        try await rig.until("the order of the person is there") { await rig.broker.openOrders().contains { $0.permId == placed } }
        let order = try #require(await rig.broker.openOrders().first { $0.permId == placed })
        #expect(order.clientId == 0)
        await rig.end()
    }

    /// The symbols the mock was asked for a standing quote of, with the moment.
    private static func standing(_ gateway: MockGateway) async -> [(symbol: String, at: Date)] {
        await gateway.requests.filter { $0.message.name == "MarketDataRequest" && !$0.message.flag("snapshot") }
            .map { ($0.message.group("contract")?.text("symbol") ?? "", $0.at) }
    }

    @Test("A list of TWS holds 96 lines: Keel starts at 95, is refused, settles below, lets go what is out of sight, and finds its way up")
    func listOfTWS() async throws {
        var limits = MockGateway.Limits.none
        limits.quoteLines = 100
        let rig = await BrokerRig(limits: limits)
        #expect(await rig.client.currentDataBudget().marketDataLinesLimit == 95, "The ceiling of the login before anybody refused.")
        await rig.gateway.setProgram(.tws(listLines: 96))
        try await rig.broker.connect()
        let out = try ["SPY", "QQQ"].map { try Contract.stock($0) }
        let rows = try ["TSLA", "MSFT"].map { try Contract.stock($0) }
        let alert = BrokerRig.apple, order = try Contract.stock("NVDA")
        var places: [String: QuotePlace] = [alert.id: QuotePlace(.held, order: 2), order.id: QuotePlace(.order)]
        for contract in out { places[contract.id] = QuotePlace(.outOfSight) }
        for contract in rows { places[contract.id] = QuotePlace(.rows) }
        await rig.broker.subscribeQuotes(out + rows)
        await rig.broker.rankQuotes(places)
        await rig.broker.subscribeQuotes([alert], for: .alert)
        await rig.broker.subscribeQuotes([order], for: .order)
        await rig.broker.rankQuotes(places)

        /// The symbols of the lines that are open at the mock.
        func symbolsWithLines() async -> Set<String> {
            var symbols: [String: String] = [:]
            for request in await rig.gateway.requests(named: "MarketDataRequest") {
                symbols["quotes \(request.integer("reqId") ?? 0)"] = request.group("contract")?.text("symbol")
            }
            return Set(await rig.gateway.openLines.compactMap { symbols[$0] })
        }
        // Four lines are open for a moment before the last refusal is answered, too: it counts whose they are.
        try await rig.until("Keel settled at the four lines that are left: out of sight went first, the alert and the order kept theirs") {
            let limit = await rig.client.currentDataBudget().marketDataLinesLimit
            return await symbolsWithLines() == ["AAPL", "NVDA", "TSLA", "MSFT"] && limit == 4
        }
        let lined = await rig.client.currentDataBudget().marketDataLinesUsed
        #expect(lined == 4)
        let standing = await Self.standing(rig.gateway)
        try await rig.until("the alert, the order and the rows have their lines") {
            let budget = await rig.client.marketDataBudget
            let live = Set(budget.activeQuoteLines.map(\.target.symbol))
            return live == ["AAPL", "NVDA", "TSLA", "MSFT"]
        }

        // While the list of TWS stays, Keel tries once a minute for what waits, and does not ask again and again in between.
        let settled = rig.clock.now, asked = standing.count
        try await rig.until("three minutes of the clock") { rig.clock.now.timeIntervalSince(settled) > 185 }
        let tries = await Self.standing(rig.gateway).dropFirst(asked)
        #expect(tries.count <= 6, "\(tries.map(\.symbol))")
        for one in tries {
            let near = tries.filter { abs($0.at.timeIntervalSince(one.at)) < 50 }
            #expect(near.count <= 2, "More than the two that wait within a minute: \(near.map(\.symbol))")
        }
        #expect(Set(tries.map(\.symbol)).isSubset(of: ["SPY", "QQQ"]))

        // TWS closes its list: within a minute or two the two that waited have lines.
        await rig.gateway.setProgram(.tws(listLines: 0))
        try await rig.until("everything has a line") {
            Set(await rig.client.marketDataBudget.activeQuoteLines.map(\.target.symbol)) == ["AAPL", "NVDA", "TSLA", "MSFT", "SPY", "QQQ"]
        }
        await rig.end()
    }
}

/// The ceiling of the lines when another program of the login holds some of them (`A201`, point 6): computed on the budget alone, with a
/// login of 100 lines of which others hold `others`.
@Suite("A201: the true number of market data lines")
struct TrueNumberOfLinesA201Tests {
    private static func target(_ symbol: String) -> IBSubscriptionTarget {
        IBSubscriptionTarget(wireContract: IBWireContract(symbol: symbol, secType: "STK", exchange: "SMART", currency: "USD"), contractId: symbol)
    }

    /// What IBKR does with the requests of Keel: it opens a line while the login has one, else it answers 101.
    private struct Login {
        var free: Int
        var open: [Int32: String] = [:]
        var asked = 0
        var refusals = 0

        mutating func carry(_ requests: [IBRequest], _ budget: inout MarketDataBudget, _ number: () -> Int32) {
            for request in requests {
                switch request {
                case .cancelMktData(let cancel): open[cancel.reqId] = nil
                case .reqMktData(let line):
                    asked += 1
                    if open.count < free {
                        open[line.reqId] = line.contract.symbol
                    } else {
                        refusals += 1
                        let resolution = budget.handleMaxTickersError101(failedReqId: line.reqId, allocateReqId: number)
                        carry(resolution.wireRequests, &budget, number)
                    }
                default: break
                }
            }
        }
    }

    private static let held = (0..<10).map { "H\($0)" }
    private static let rows = (0..<50).map { "R\($0)" }
    private static let outOfSight = (0..<40).map { "O\($0)" }

    @Test("Keel starts at 95 lines; others hold 60, 40 or 6 of the 100: refused at 40, 60 and 94, it settles there, the places decide who keeps one, and it finds its way up", arguments: [60, 40, 6])
    func refusedAndBack(others: Int) {
        var next: Int32 = 0
        func number() -> Int32 { next += 1; return next }
        var budget = MarketDataBudget(configuration: IBMarketDataBudgetConfiguration())
        #expect(budget.effectiveSharedLineCeiling == 95 && budget.brokerDataBudget().marketDataLinesLimit == 95)
        var places: [String: QuotePlace] = [:]
        for (index, symbol) in Self.held.enumerated() { places[Self.target(symbol).key] = QuotePlace(.held, order: index) }
        for (index, symbol) in Self.rows.enumerated() { places[Self.target(symbol).key] = QuotePlace(.rows, order: index) }
        for (index, symbol) in Self.outOfSight.enumerated() { places[Self.target(symbol).key] = QuotePlace(.outOfSight, order: index) }
        var login = Login(free: 100 - others)
        login.carry(budget.rank(places, allocateReqId: number).requests, &budget, number)
        // The lowest places ask first: whoever comes later with a higher place takes their lines.
        for symbol in Self.outOfSight + Self.rows + Self.held {
            login.carry(budget.acquireQuote(target: Self.target(symbol), allocateReqId: number).wireRequests, &budget, number)
        }
        let free = 100 - others
        #expect(login.refusals >= 1, "Refused at \(free)")
        #expect(login.open.count == free && budget.activeSharedLineCount == free, "Settled at \(budget.activeSharedLineCount) of \(free)")
        #expect(budget.effectiveSharedLineCeiling == free)
        let live = Set(login.open.values)
        #expect(Set(Self.held).isSubset(of: live), "Positions, orders and alerts keep their prices.")
        let rowsWaiting = Self.rows.contains { !live.contains($0) }
        #expect(!rowsWaiting || Self.outOfSight.allSatisfy { !live.contains($0) }, "What is out of sight goes first.")

        // While nothing is freed, a minute brings at most five tries, and nobody is asked twice in it.
        for _ in 0..<3 {
            let before = login.asked
            login.carry(budget.raiseCeiling(allocateReqId: number), &budget, number)
            #expect(login.asked - before <= 5)
            #expect(login.open.count == free && Set(Self.held).isSubset(of: Set(login.open.values)))
        }

        // The other program lets its lines go: five more a minute, up to 95, and not a request more than the lines that are new.
        login.free = 100
        let askedBefore = login.asked
        var minutes = 0
        while budget.effectiveSharedLineCeiling < 95, minutes < 30 {
            let before = login.asked
            login.carry(budget.raiseCeiling(allocateReqId: number), &budget, number)
            #expect(login.asked - before <= 5)
            minutes += 1
        }
        #expect(budget.effectiveSharedLineCeiling == 95 && budget.dynamicError101Ceiling == nil)
        #expect(login.open.count == 95)
        #expect(login.asked - askedBefore == 95 - free, "Each new line was asked for once.")
        #expect(Self.outOfSight.filter { !login.open.values.contains($0) }.count == 5, "The last five of the lowest places wait.")
    }
    @Test("All 95 are asked for before the first answer comes, and others hold 60, 40 or 6: it settles there too, held positions first, and the requests come to an end", arguments: [60, 40, 6])
    func allAtOnce(others: Int) {
        var next: Int32 = 0
        func number() -> Int32 { next += 1; return next }
        var budget = MarketDataBudget(configuration: IBMarketDataBudgetConfiguration())
        var places: [String: QuotePlace] = [:]
        for (index, symbol) in Self.held.enumerated() { places[Self.target(symbol).key] = QuotePlace(.held, order: index) }
        for (index, symbol) in Self.rows.enumerated() { places[Self.target(symbol).key] = QuotePlace(.rows, order: index) }
        for (index, symbol) in Self.outOfSight.enumerated() { places[Self.target(symbol).key] = QuotePlace(.outOfSight, order: index) }
        var underway: [IBRequest] = budget.rank(places, allocateReqId: number).requests
        for symbol in Self.outOfSight + Self.rows + Self.held {
            underway += budget.acquireQuote(target: Self.target(symbol), allocateReqId: number).wireRequests
        }
        // IBKR works on them one after another, and each refusal can bring a request more at the end.
        let free = 100 - others
        var open: [Int32: String] = [:], asked = 0
        while !underway.isEmpty, asked < 2_000 {
            switch underway.removeFirst() {
            case .cancelMktData(let cancel): open[cancel.reqId] = nil
            case .reqMktData(let line):
                asked += 1
                if open.count < free {
                    open[line.reqId] = line.contract.symbol
                } else {
                    underway += budget.handleMaxTickersError101(failedReqId: line.reqId, allocateReqId: number).wireRequests
                }
            default: break
            }
        }
        #expect(asked <= 300, "\(asked) requests")
        #expect(open.count <= free && open.count >= free - 1 && budget.activeSharedLineCount == open.count, "\(open.count) of \(free)")
        #expect(Set(Self.held).isSubset(of: Set(open.values)), "\(open.values.sorted())")
    }
}
