import Foundation
import Synchronization
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import KeelTestSupport
import KeelWire

/// Captures every exact wire frame written by `IBClient` onto the transport to `MockGateway`.
private final class WireByteRecorder: Sendable {
    private let chunks = Mutex<[Data]>([])

    func append(_ data: Data) {
        chunks.withLock { $0.append(data) }
    }

    func reset() {
        chunks.withLock { $0.removeAll() }
    }

    var frames: [Data] {
        chunks.withLock { $0 }
    }

    var allBytes: Data {
        chunks.withLock { list in
            var joined = Data()
            for chunk in list { joined.append(chunk) }
            return joined
        }
    }
}

private final class ByteTapTransport: IBTransport, Sendable {
    private let inner: any IBTransport
    private let recorder: WireByteRecorder

    init(inner: any IBTransport, recorder: WireByteRecorder) {
        self.inner = inner
        self.recorder = recorder
    }

    var isConnected: Bool { get async { await inner.isConnected } }
    func connect() async throws { try await inner.connect() }
    func send(_ data: Data) async throws {
        recorder.append(data)
        try await inner.send(data)
    }
    func receive() async throws -> Data? { try await inner.receive() }
    func close() async { await inner.close() }
}

@Suite("A161: IB wire bytes never change with Time zone or Time format", .timeLimit(.minutes(3)))
@MainActor
struct ClockWireBytesA161Tests {
    private struct StoreWireCapture {
        let placeOrderRequests: [WireMessage]
        let placeOrderPayloads: [[UInt8]]
        let aaplHistoricalRequests: [WireMessage]
        let aaplHistoricalPayloads: [[UInt8]]
        let executionRequests: [WireMessage]
    }

    private func firstDiffDescription(_ a: Data, _ b: Data) -> String {
        let limit = min(a.count, b.count)
        for i in 0..<limit where a[i] != b[i] {
            let lo = max(0, i - 16), hi = min(limit, i + 24)
            let sa = String(decoding: a[lo..<hi], as: UTF8.self)
            let sb = String(decoding: b[lo..<hi], as: UTF8.self)
            return "first diff at byte \(i)/\(a.count) vs \(b.count): a='\(sa)' b='\(sb)'"
        }
        return "prefix matched, lengths \(a.count) vs \(b.count)"
    }

    /// Runs identical orders (Good After, GTD, price + time conditions), history requests, and executions
    /// through `KeelStore` -> `IBBroker` -> `IBClient` -> `MockGateway` and captures exact wire messages and encoded payloads.
    private func recordStoreWireTraffic(zone: TimeZoneChoice, format: TimeFormatChoice) async throws -> StoreWireCapture {
        let scenario = WireScenarioBuilder.paperDay()
        let rig = await BrokerRig(scenario)
        rig.holdsClock(true)

        var initialSettings = KeelSettings()
        initialSettings.timeZone = zone
        initialSettings.timeFormat = format
        let (store, root) = try await KeelStore.makeIsolated(
            broker: rig.broker,
            clock: rig.clock,
            initialSettings: initialSettings,
            firstStart: .empty
        )
        defer { try? FileManager.default.removeItem(at: root) }

        try await store.start()
        await store.flushBrokerEvents()

        let aapl = try Contract.stock("AAPL", conId: 265_598, name: "Apple Inc", primaryExchange: "NASDAQ")

        // 1. Limit order with Good After time typed in the user's chosen zone & format (A162) -> canonical NY draft -> identical IBKR wire bytes!
        let typedGoodAfter: String = switch (zone, format) {
        case (.newYork, .hour12): "3:30 PM"
        case (.newYork, .hour24): "15:30"
        case (.hongKong, .hour12): "4:30 AM"
        case (.hongKong, .hour24): "04:30"
        case (.sydney, .hour12): "7:30 AM"
        case (.sydney, .hour24): "07:30"
        case (.losAngeles, .hour12): "12:30 PM"
        case (.losAngeles, .hour24): "12:30"
        default: "3:30 PM"
        }
        let localMin = try #require(TypedTime.parseMinute(typedGoodAfter, clock: store.localizer.clock))
        let nyMin = TypedTime.easternMinuteOfDay(forLocalMinute: localMin, in: store.localizer.clock, now: rig.clock.now)
        let canonicalGoodAfter = KeelFormat.timeOfDay(minute: nyMin)
        #expect(canonicalGoodAfter == "3:30 PM")

        let gatPlaced = try await store.placeOrder(BrokerOrderRequest(
            accountId: "DU0000000", contract: aapl, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 220.50,
            tif: .day, goodAfterTime: canonicalGoodAfter, tradingHours: .regular
        ))
        #expect(gatPlaced.totalQuantity == 10)

        // 2. GTD limit order with extended hours
        let gtdPlaced = try await store.placeOrder(BrokerOrderRequest(
            accountId: "DU0000000", contract: aapl, side: .buy, orderType: "LMT", quantity: 15, limitPrice: 219.00,
            tif: .gtd, goodTillDate: "20261218", tradingHours: .extended
        ))
        #expect(gtdPlaced.tif == .gtd)

        // 3. Conditional order with both a price condition and a time condition
        let priceCond = OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", conId: 756_733, exchange: "ARCA", threshold: 605.0)
        let timeCond = OrderConditionSpec(kind: .time, operator: .above, timeString: "20261204 15:00:00 US/Eastern")
        _ = try await store.placeOrder(BrokerOrderRequest(
            accountId: "DU0000000", contract: aapl, side: .sell, orderType: "LMT", quantity: 5, limitPrice: 230.00,
            tif: .day, tradingHours: .regular, conditions: [priceCond, timeCond]
        ))

        // 4. Market order that executes immediately at MockGateway
        _ = try await store.placeOrder(BrokerOrderRequest(
            accountId: "DU0000000", contract: aapl, side: .buy, orderType: "MKT", quantity: 5,
            tif: .day, tradingHours: .regular
        ))

        // 5. Historical bar requests (intraday and daily)
        let bars5m = try await rig.broker.bars(contract: aapl, interval: .minute5, query: .latest(count: 10), extendedHours: true, keepUpToDate: false)
        let bars1d = try await rig.broker.bars(contract: aapl, interval: .day1, query: .latest(count: 5), extendedHours: false, keepUpToDate: false)
        #expect(!bars5m.isEmpty && !bars1d.isEmpty)

        await store.flushBrokerEvents()
        let placeOrders = await rig.gateway.requests(named: "PlaceOrderRequest")
        let histReqs = await rig.gateway.requests(named: "HistoricalDataRequest").filter {
            if case .group(let contract) = $0["contract"],
               case .text(let sym) = contract["symbol"],
               case .text(let what) = $0["whatToShow"] {
                return sym == "AAPL" && what == "TRADES"
            }
            return false
        }
        let execReqs = await rig.gateway.requests(named: "ExecutionRequest")
        #expect(placeOrders.count == 4)
        #expect(histReqs.count >= 2)
        #expect(await rig.gateway.wireFaults == [])

        var faults: [String] = []
        let placePayloads = placeOrders.compactMap { WireCoder.payload($0, serverVersion: 228, faults: &faults) }
        let histPayloads = histReqs.compactMap { msg -> [UInt8]? in
            // Normalize only the auto-incremented reqId (startup subscriptions run concurrently); every time/date/duration/hours field stays raw.
            let normalized = msg.setting("reqId", 0)
            return WireCoder.payload(normalized, serverVersion: 228, faults: &faults)
        }
        #expect(faults.isEmpty)

        await store.shutdown()
        await rig.end()
        return StoreWireCapture(
            placeOrderRequests: placeOrders,
            placeOrderPayloads: placePayloads,
            aaplHistoricalRequests: histReqs,
            aaplHistoricalPayloads: histPayloads,
            executionRequests: execReqs
        )
    }

    /// Runs the sequential order + history + execution wire calls directly on `IBBroker` after `connect()`
    /// while `ShownClock` is active for each zone, comparing raw bytes written directly onto the `IBTransport`.
    private func recordSequentialRawWireBytes(zone: TimeZoneChoice, format: TimeFormatChoice) async throws -> Data {
        let scenario = WireScenarioBuilder.paperDay()
        let recorder = WireByteRecorder()
        let rig = await BrokerRig(
            scenario,
            wrap: { ByteTapTransport(inner: $0, recorder: recorder) }
        )
        rig.holdsClock(true)
        let clock = ShownClock(zone: zone, format: format)
        let loc = Localizer(language: .english, clock: clock)
        _ = loc.formattedTimeWithZone(of: scenario.moment)

        try await rig.broker.connect()
        // Reset after connect() (which dispatches concurrent startup account/order queries) so all subsequent calls are strictly sequential.
        recorder.reset()

        let aapl = try Contract.stock("AAPL", conId: 265_598, name: "Apple Inc", primaryExchange: "NASDAQ")
        _ = try await rig.broker.placeOrder(BrokerOrderRequest(
            accountId: "DU0000000", contract: aapl, side: .buy, orderType: "LMT", quantity: 10, limitPrice: 220.50,
            tif: .day, goodAfterTime: "3:30 PM", tradingHours: .regular
        ))
        _ = try await rig.broker.placeOrder(BrokerOrderRequest(
            accountId: "DU0000000", contract: aapl, side: .buy, orderType: "LMT", quantity: 15, limitPrice: 219.00,
            tif: .gtd, goodTillDate: "20261218", tradingHours: .extended
        ))
        _ = try await rig.broker.placeOrder(BrokerOrderRequest(
            accountId: "DU0000000", contract: aapl, side: .sell, orderType: "LMT", quantity: 5, limitPrice: 230.00,
            tif: .day, tradingHours: .regular,
            conditions: [
                OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", conId: 756_733, exchange: "ARCA", threshold: 605.0),
                OrderConditionSpec(kind: .time, operator: .above, timeString: "20261204 15:00:00 US/Eastern")
            ]
        ))
        _ = try await rig.broker.placeOrder(BrokerOrderRequest(
            accountId: "DU0000000", contract: aapl, side: .buy, orderType: "MKT", quantity: 5, tif: .day, tradingHours: .regular
        ))
        _ = try await rig.broker.bars(contract: aapl, interval: .minute5, query: .latest(count: 10), extendedHours: true, keepUpToDate: false)
        _ = try await rig.broker.bars(contract: aapl, interval: .day1, query: .latest(count: 5), extendedHours: false, keepUpToDate: false)
        _ = await rig.broker.executions(of: AccountNumber(written: "DU0000000"))

        #expect(await rig.gateway.wireFaults == [])
        let bytes = recorder.allBytes
        await rig.end()
        return bytes
    }

    @Test("MockGateway receives the exact same wire bytes in New York 12h, Hong Kong 24h, Sydney 12h, and Los Angeles 24h")
    func wireBytesAreIdenticalAcrossAllZones() async throws {
        // 1. Raw IBTransport bytes for sequential orders + intraday/daily bars + executions
        let seqNY = try await recordSequentialRawWireBytes(zone: .newYork, format: .hour12)
        let seqHK = try await recordSequentialRawWireBytes(zone: .hongKong, format: .hour24)
        let seqSyd = try await recordSequentialRawWireBytes(zone: .sydney, format: .hour12)
        let seqLA = try await recordSequentialRawWireBytes(zone: .losAngeles, format: .hour24)
        #expect(!seqNY.isEmpty)
        #expect(seqHK == seqNY, "HK 24h raw wire bytes differed: \(firstDiffDescription(seqNY, seqHK))")
        #expect(seqSyd == seqNY, "Sydney 12h raw wire bytes differed: \(firstDiffDescription(seqNY, seqSyd))")
        #expect(seqLA == seqNY, "LA 24h raw wire bytes differed: \(firstDiffDescription(seqNY, seqLA))")

        // 2. Full KeelStore traffic with active Time zone & Time format settings
        let storeNY = try await recordStoreWireTraffic(zone: .newYork, format: .hour12)
        let storeHK = try await recordStoreWireTraffic(zone: .hongKong, format: .hour24)
        let storeSyd = try await recordStoreWireTraffic(zone: .sydney, format: .hour12)
        let storeLA = try await recordStoreWireTraffic(zone: .losAngeles, format: .hour24)

        for (label, cap) in [("HK 24h", storeHK), ("Sydney 12h", storeSyd), ("LA 24h", storeLA)] {
            #expect(cap.placeOrderRequests == storeNY.placeOrderRequests, "\(label) PlaceOrderRequest wire messages differed")
            #expect(cap.placeOrderPayloads == storeNY.placeOrderPayloads, "\(label) PlaceOrderRequest raw payloads differed")
            #expect(cap.aaplHistoricalPayloads == storeNY.aaplHistoricalPayloads, "\(label) AAPL HistoricalDataRequest payloads differed")
            #expect(cap.executionRequests == storeNY.executionRequests, "\(label) ExecutionRequest wire messages differed")
        }
    }
}
