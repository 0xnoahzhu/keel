import Foundation
import Testing
import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage

/// The faults of `PLAN.md` A53 as the person meets them: Keel itself (`KeelStore`) over `IBBroker` over the mock gateway. What the
/// store shows is asked of the store; why, of the log alone.
@Suite("A53: Keel over the mock gateway, told from the log", .timeLimit(.minutes(2)))
@MainActor
struct LoggedStoreTests {
    @MainActor private struct Desk {
        let room: LoggedGatewayTests.Room
        let rig: BrokerRig
        let store: KeelStore
        private let root: URL

        init(
            configure: @Sendable (inout IBBrokerConfiguration) -> Void = { _ in },
            configureClient: @Sendable (inout IBClientConfiguration) -> Void = { _ in }
        ) async throws {
            room = try LoggedGatewayTests.Room()
            rig = await BrokerRig(
                configure: configure, configureClient: configureClient, keelLog: room.writer.log, lastMinutes: room.minutes
            )
            (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
            try await store.start()
        }

        func end() async {
            await rig.gateway.resume()
            await store.shutdown()
            await rig.gateway.shutDown()
            room.end()
            try? FileManager.default.removeItem(at: root)
        }
    }

    @Test("An order stays at Sending: the log names the order, its question without an answer, and what Keel made of it")
    func sending() async throws {
        let desk = try await Desk(configure: { $0.orderAnswerSeconds = 3 })
        await desk.rig.gateway.hang()
        let request = BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)
        let placed = try await desk.store.placeOrder(request)
        #expect(placed.status == .pendingSubmit && desk.store.liveOpenOrders.first { $0.id == placed.id }?.status == .pendingSubmit)
        let sent = try #require(desk.room.lines(.out, "placeOrder").first)
        let orderId = try #require(sent["orderId"]?.integer)
        #expect(desk.room.lines(.order, "no-answer").first?["orderId"]?.integer == orderId)
        #expect(desk.room.lines(.question, "sent").contains { $0["question"] == sent["question"] })
        #expect(!desk.room.lines(.question, "answered").contains { $0["question"] == sent["question"] })
        await desk.end()
    }

    @Test("The log cannot be written: the order leaves all the same")
    func noFile() async throws {
        let desk = try await Desk()
        let folder = desk.room.writer.folder.path(percentEncoded: false)
        // Nothing can be opened, made or found in it any more; the file that is open is taken away.
        for day in try FileManager.default.contentsOfDirectory(atPath: folder) { try FileManager.default.removeItem(atPath: folder + "/" + day) }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder) }
        desk.rig.clock.advance(by: .seconds(1))
        let request = BrokerOrderRequest(contract: BrokerRig.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200)
        let placed = try await desk.store.placeOrder(request)
        #expect(desk.store.liveOpenOrders.contains { $0.id == placed.id })
        #expect(await desk.rig.gateway.requests(named: "PlaceOrderRequest").count == 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder)
        await desk.end()
    }

    @Test("The connection is lost at night and comes back: when it went, why, each attempt, and that everything was asked for again")
    func night() async throws {
        let desk = try await Desk()
        try await desk.rig.until("the lists have their lines") { !desk.room.lines(.out, "reqMktData").isEmpty }
        await desk.rig.gateway.dropConnections()
        try await desk.rig.until("Keel knows of the loss") { !desk.room.lines(.gateway, "lost").isEmpty }
        try await desk.rig.until("Keel is connected again") {
            desk.store.connectionState.isConnected && !desk.room.lines(.gateway, "recovered").isEmpty
        }
        let gateway = desk.room.lines(.gateway).map(\.event)
        let lost = try #require(gateway.firstIndex(of: "lost")), coming = try #require(gateway.firstIndex(of: "coming-back"))
        let back = try #require(gateway.firstIndex(of: "recovered"))
        #expect(lost < coming && coming < back && gateway.count { $0 == "connected" } == 2)
        // The lines of the lists were open before and are open again, on the new connection.
        let asked = desk.room.lines(.out, "reqMktData")
        #expect(asked.contains { $0["connection"]?.integer == 1 } && asked.contains { $0["connection"]?.integer == 2 })
        #expect(desk.room.aside.contains { $0.contains("connection-lost") })
        await desk.end()
    }

    @Test("A chart has a hole: the log says that IBKR sent it so, and where the candles are missing")
    func hole() async throws {
        let desk = try await Desk()
        let start = try #require(TradeDate(yyyymmdd: "20261203")).easternDate(hour: 11, minute: 0, second: 0)
        await desk.rig.gateway.loseCandles(DateInterval(start: start, duration: 29 * 60))
        desk.store.market.setNeeds(
            [.bars(BrokerRig.apple, interval: .minute5, extendedHours: false, live: false, count: 200)], for: .tradeChart
        )
        try await desk.rig.until("the chart has its candles") {
            desk.store.market.bars(BrokerRig.apple, interval: .minute5).value?.isEmpty == false
        }
        let shown = try #require(desk.store.market.bars(BrokerRig.apple, interval: .minute5).value)
        #expect(!shown.contains { $0.timestamp >= start && $0.timestamp < start.addingTimeInterval(1_800) })
        let line = try #require(desk.room.lines(.data, "candles").first { ($0["holes"]?.integer ?? 0) > 0 })
        #expect(line["symbol"]?.text == "AAPL" && line["came"] == line["used"] && line["holes"]?.integer == 1)
        #expect(line["firstHole"]?.text?.hasPrefix("2026-12-03T10:55") == true && line["firstHoleEnds"]?.text?.hasPrefix("2026-12-03T11:30") == true)
        await desk.end()
    }

    @Test("The figures of the account differ from TWS: the log has the figure as IBKR sent it, and Keel shows the same")
    func figures() async throws {
        let desk = try await Desk()
        await desk.rig.gateway.setAccount(money: ["NetLiquidation": 123_456.78])
        try await desk.rig.until("Keel shows the new figure") { desk.store.liveAccount?.netLiquidation == 123_456.78 }
        let rounds = desk.room.lines(.in).filter { ["accountValue", "accountSummary"].contains($0.event) }
        let told = rounds.compactMap { $0["changed"]?.fields?["NetLiquidation"]?.number }
        #expect(told.count >= 2 && told.last == desk.store.liveAccount?.netLiquidation)
        await desk.end()
    }

    @Test("A search is never answered: the person sees nothing found, the log says that no answer came")
    func search() async throws {
        let desk = try await Desk(configureClient: { $0.requestAnswerSeconds = 20 })
        await desk.rig.gateway.hang()
        desk.store.searchSymbolsForPalette("ZWIEBEL")
        try await desk.rig.until("the search has given up") { desk.store.symbolSearchReading("ZWIEBEL").error != nil }
        let given = try #require(desk.room.lines(.question, "given-up").last { $0["message"]?.text == "reqMatchingSymbols" })
        #expect(given["why"]?.text == "no answer in time")
        #expect(try LoggedGatewayTests.everything(in: desk.room).firstRange(of: Data("ZWIEBEL".utf8)) == nil)
        await desk.end()
    }
}
