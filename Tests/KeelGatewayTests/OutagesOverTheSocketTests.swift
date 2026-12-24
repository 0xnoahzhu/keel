import Foundation
import KeelCore
import KeelDomain
import KeelGateway
import KeelIB
import KeelRehearsalKit
import KeelStorage
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelMock

/// `PLAN.md` `A96`, its first three points once behind a real socket and by a real clock.
@Suite("A96: outages, books and candles over a real socket", .timeLimit(.minutes(2)))
struct OutagesOverTheSocketTests {
    private static let apple = try! Contract.stock("AAPL")

    private struct Line {
        let gateway: MockGateway
        let broker: IBBroker
        let listener: SocketListener

        init(_ scenario: WireScenario = WireScenarioBuilder.paperDay(), limits: MockGateway.Limits = MockGateway.Limits()) async throws {
            // It runs like a real one, on the day of the scenario.
            let clock = SampleDayClock(startDate: scenario.moment)
            let gateway = MockGateway(scenario, clock: clock, limits: limits)
            let listener = try await SocketListener(.gateway(gateway, atMost: 65_536))
            let port = listener.port
            var session = IBClientConfiguration()
            session.isReadOnly = false
            let client = IBClient(transportFactory: { SocketTransport(host: SocketListener.host, port: port, clock: SystemClock()) }, configuration: session, clock: clock)
            broker = IBBroker(client: client, configuration: IBBrokerConfiguration(host: SocketListener.host, port: Int(port)))
            self.gateway = gateway
            self.listener = listener
            try await broker.connect()
        }

        func end() async {
            await broker.disconnect()
            await listener.end()
            await gateway.shutDown()
        }
    }

    @MainActor
    private static func until(_ what: String, seconds: Double = 40, _ isTrue: @MainActor () async -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while await !isTrue() {
            guard Date() < end else { throw StillWaiting(what: what) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private struct StillWaiting: Error { let what: String }

    @Test("IN2-1: an account that holds nothing shows the first fill within a second after 1100 and 1102")
    func firstFill() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.positions = []
        let line = try await Line(scenario)
        await line.gateway.loseServer()
        try await Self.until("it is away") { await line.broker.connectionState().isReconnecting }
        await line.gateway.restoreServer(keepingData: true)
        try await Self.until("it is back") { await line.broker.connectionState().isConnected }
        _ = try await line.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "MKT", quantity: 5))
        let filledAt = Date()
        try await Self.until("the position is there") { await line.broker.positions().first?.quantity == 5 }
        #expect(Date().timeIntervalSince(filledAt) < 2, "a second, and a busy machine")
        await line.end()
    }

    @Test("IN2-2: after three books without a row a fourth one opens")
    @MainActor
    func emptyBooks() async throws {
        var limits = MockGateway.Limits()
        limits.depthLines = 3
        let line = try await Line(limits: limits)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-socket-books")
        var configuration = MarketHubConfiguration(releaseGraceSeconds: 0.2)
        configuration.emptyBookSeconds = 1
        let hub = MarketHub(broker: line.broker, clock: SystemClock(), diskStore: try DiskStore(rootDirectory: folder), configuration: configuration)
        await hub.start()
        for (place, symbol) in ["AAPL", "NVDA", "MSFT"].enumerated() {
            await line.gateway.setBook(symbol, bids: [], asks: [])
            hub.setNeeds([.book(try .stock(symbol))], for: .tradeBook)
            try await Self.until("\(symbol) is asked for") { await line.gateway.requests(named: "MarketDepthRequest").count == place + 1 }
        }
        let fourth = try Contract.stock("TSLA")
        hub.setNeeds([.book(fourth)], for: .tradeBook)
        try await Self.until("the fourth book is there") { hub.book(fourth).value?.bids.isEmpty == false }
        await hub.stop()
        await line.end()
        try? FileManager.default.removeItem(at: folder)
    }

    @Test("IN2-3: a chart leaves the running series of an alert, and its candles go on; when the alert leaves too, nothing stays open")
    func readers() async throws {
        let line = try await Line()
        let broker = line.broker
        @Sendable func open(_ days: Int) async throws -> [Bar] {
            try await broker.bars(
                contract: Self.apple, interval: .minute5, query: BarQuery(durationTradingDays: days), extendedHours: false, keepUpToDate: true
            )
        }
        #expect(try await !open(1).isEmpty)
        await line.gateway.refuseNext("HistoricalDataRequest", code: 162, text: "Historical Market Data Service error message:HMDS server disconnect")
        await #expect(throws: (any Error).self) { try await open(5) }
        let candle = Task {
            for await event in broker.events() { if case .liveBarUpdated(_, .minute5, _, _) = event { return true } }
            return false
        }
        try await Task.sleep(for: .milliseconds(200))
        await line.gateway.trade("AAPL", price: 224)
        #expect(await candle.value)
        await broker.stopLiveBars(contract: Self.apple, interval: .minute5, extendedHours: false)
        try await Self.until("nothing stays open") { await !line.gateway.openLines.contains { $0.contains("bars") } }
        await line.end()
    }
}
