import Foundation
import Testing
import KeelDomain
import KeelIB
import KeelMock
import KeelTestSupport
import KeelWire

/// Keel leaves a Gateway with any account that is not a paper account, before it asks anything of it (`H01`).
@Suite("H01: paper accounts only", .timeLimit(.minutes(2)))
struct PaperOnlyTests {
    private static func names(_ gateway: MockGateway, from start: Int = 0) async -> [String] {
        await gateway.requests.dropFirst(start).map(\.message.name)
    }

    /// Ten minutes of the clock, with time for everybody to do what they would do in them.
    private static func tenMinutes(_ clock: TestClock) async {
        for _ in 0..<20 {
            clock.advance(seconds: 30)
            try? await Task.sleep(for: .milliseconds(4))
        }
    }

    @Test("A list with one name that is no paper account: Keel has greeted and said who it is, and nothing else, for ten minutes", arguments: [
        "U1234567", "DU1234567,U1234567", "U1234567,DU1234567", "DU1234567,U1234567,", "DU1234567,,DU7654321", ",DU1234567", "DU1234567, ",
        "F1234567", "I1234567", "du1234567", "DU12345x7", "D", "nonsense", ","
    ])
    func notPaper(_ list: String) async throws {
        let rig = await BrokerRig()
        await rig.gateway.setAccountsList(list)
        await #expect(throws: BrokerError.gatewayProblem(.notPaper)) { try await rig.broker.connect() }
        #expect(await rig.broker.gatewayInfo().problem == .notPaper)
        #expect(await rig.broker.connectionState() == .disconnected)
        #expect(await rig.gateway.connectedClients == [])
        await Self.tenMinutes(rig.clock)
        #expect(await Self.names(rig.gateway) == ["StartApiRequest"])
        await rig.end()
    }

    @Test("Paper accounts are let in, also with a comma after the last one", arguments: ["DU1234567", "DU1234567,", "DU1234567,DU7654321", "DF1234567"])
    func paper(_ list: String) async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.setAccountsList(list)
        #expect(try await rig.client.connect().managedAccounts == list.split(separator: ",").map(String.init))
        await rig.end()
    }

    @Test("Without the one exception for tests no live account gets in")
    func exception() async throws {
        var configuration = MockGatewayRig.wideOpen()
        #expect(!configuration.admitsLiveAccounts && !IBClientConfiguration().admitsLiveAccounts)
        configuration.admitsLiveAccounts = true
        let rig = await MockGatewayRig(configuration: configuration)
        await rig.gateway.setAccountsList("U1234567")
        #expect(try await rig.client.connect().managedAccounts == ["U1234567"])
        await rig.end()
    }

    @Test("A list that comes late is asked for and checked like any other", arguments: [("DU1234567", true), ("DU1234567,U1234567", false)])
    func lateList(_ list: String, _ isPaper: Bool) async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.setWelcome(.accountsOnRequest)
        await rig.gateway.setAccountsList(list)
        let connecting = Task { try await rig.client.connect() }
        try await rig.sleepers(2)
        rig.clock.advance(seconds: 2)
        if isPaper {
            #expect(try await connecting.value.managedAccounts == ["DU1234567"])
        } else {
            await #expect(throws: IBClientError.notPaper) { try await connecting.value }
            await Self.tenMinutes(rig.clock)
            #expect(await Self.names(rig.gateway) == ["StartApiRequest", "ManagedAccountsRequest"])
        }
        await rig.end()
    }

    @Test("No list at all, or an empty one: Keel asks once and gives up at the limit of the greeting", arguments: [true, false])
    func noList(_ isEmpty: Bool) async throws {
        let rig = await MockGatewayRig()
        await rig.gateway.setWelcome(.accountsOnRequest)
        if isEmpty { await rig.gateway.setAccountsList("") } else { await rig.gateway.interruptNext("ManagedAccountsRequest", .silence) }
        let connecting = Task { try await rig.client.connect() }
        try await rig.sleepers(2)
        rig.clock.advance(seconds: 2)
        _ = await rig.gateway.waitForRequest("ManagedAccountsRequest")
        #expect(await rig.client.state == .connecting)
        rig.clock.advance(seconds: 8)
        await #expect(throws: IBClientError.namedNoAccount) { try await connecting.value }
        await Self.tenMinutes(rig.clock)
        #expect(await Self.names(rig.gateway) == ["StartApiRequest", "ManagedAccountsRequest"])
        await rig.end()
    }

    @Test("Somebody signs in to a live account while Keel is away, with lines open: no line is asked for again, and Keel stays away")
    func newLoginWhileAway() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([try .stock("AAPL"), try .stock("NVDA")])
        try await rig.until("the lines are open") { await rig.gateway.openLines.contains { $0.hasPrefix("quotes") } }
        await rig.gateway.setAccountsList("U1234567")
        await rig.gateway.dropConnections()
        let start = await rig.gateway.requests.count
        try await rig.until("Keel has given up") { await rig.broker.connectionState() == .disconnected }
        #expect(await rig.broker.gatewayInfo().problem == .notPaper)
        await Self.tenMinutes(rig.clock)
        #expect(await Self.names(rig.gateway, from: start) == ["StartApiRequest"])
        #expect(await rig.gateway.connectedClients == [])
        // The person has signed in to the paper account again, and says so.
        await rig.gateway.setAccountsList(nil)
        try await rig.broker.connect()
        #expect(await rig.broker.gatewayInfo().problem == nil)
        await rig.end()
    }

    @Test("A new list in a running session: nothing after it, not even a question")
    func runningSession() async throws {
        let rig = await MockGatewayRig()
        try await rig.client.connect()
        let start = await rig.log.count
        let count = await rig.gateway.requests.count
        await rig.gateway.nameAccounts("DU0000000,U1234567")
        _ = try await rig.log.first(from: start) {
            if case .sessionStateChanged(.disconnected(.notPaper)) = $0 { true } else { false }
        }
        await #expect(throws: IBClientError.notConnected) { try await rig.client.send(.reqPositions) }
        await Self.tenMinutes(rig.clock)
        #expect(await rig.gateway.requests.count == count)
        await rig.end()
    }

    @Test("A second list right behind the first one: whatever Keel was doing, it has left for that reason", arguments: 0..<30)
    func secondListAtOnce(_ round: Int) async throws {
        let pair = MockTransport.makePair()
        let client = IBClient(transport: pair.client, configuration: IBClientConfiguration(clientId: 7), clock: TestClock())
        let connecting = Task { try await client.connect() }
        let server = IBFrameConnection(transport: pair.server, mode: .awaitingClientAPIMagic)
        _ = try await server.readClientHandshake()
        try await server.sendServerHandshakeBanner(serverVersion: .keelMaximum, connectionTime: "20261222 02:20:00 EST")
        _ = try await server.readRequest()
        try await server.sendEvent(.nextValidId(IBNextValidIdEvent(orderId: 1)))
        try await server.sendEvent(.managedAccounts(IBManagedAccountsEvent(accountsList: "DU1234567")))
        // The second one comes at a different moment in every round.
        for _ in 0..<round { await Task.yield() }
        try await server.sendEvent(.managedAccounts(IBManagedAccountsEvent(accountsList: "U1234567")))
        do { _ = try await connecting.value } catch {
            let told = error as? IBClientError
            #expect(told == .notPaper || told == .sessionClosed(.notPaper), "\(error)")
        }
        while await client.state.isConnectedToGateway { try await Task.sleep(for: .milliseconds(1)) }
        #expect(await client.state == .disconnected(reason: .notPaper))
    }

    @Test("The broker ends for good when a live account appears in a running session")
    func runningBroker() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.nameAccounts("U1234567")
        try await rig.until("Keel has left") { await rig.broker.connectionState() == .disconnected }
        #expect(await rig.broker.gatewayInfo().problem == .notPaper)
        let count = await rig.gateway.requests.count
        await Self.tenMinutes(rig.clock)
        #expect(await rig.gateway.requests.count == count)
        #expect(await rig.gateway.connectedClients == [])
        await rig.end()
    }
}
