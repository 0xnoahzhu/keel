import Foundation
import Testing
import KeelDomain
import KeelWire
import KeelMock

/// The lock on a connection (`H01`): what may leave while Keel may only read.
@Suite("H01: the lock on what leaves", .timeLimit(.minutes(1)))
struct SendLockTests {
    /// One message of every kind there is, read from an empty body.
    static let everyKind: [IBRequest] = IBOutgoingMessageId.allCases.compactMap { id in
        try? IBMessageCodec.decodeRequest(
            from: IBWireMessageEnvelope(messageId: id.rawValue, rawMessageId: id.rawValue + 200, encoding: .protobuf, body: Data()),
            serverVersion: .keelMaximum
        )
    }

    @Test("Every kind of message is counted, and exactly these seven change something")
    func kindsAreCounted() {
        // Whoever adds a kind decides in `IBRequest.effect` what it does, and then counts it here.
        #expect(Self.everyKind.count == IBOutgoingMessageId.allCases.count)
        #expect(Set(Self.everyKind.map(\.messageId)) == Set(IBOutgoingMessageId.allCases))
        #expect(IBOutgoingMessageId.allCases.count == 68)
        let changes = Set(Self.everyKind.filter { $0.effect == .changes }.map(\.messageId))
        #expect(changes == [
            .placeOrder, .cancelOrder, .reqGlobalCancel, .exerciseOptions, .updateConfig, .setServerLogLevel, .reqAutoOpenOrders
        ])
        #expect(Self.everyKind.allSatisfy { $0.effect != .previews }, "An order without the word what-if is an order.")
    }

    private static func order(whatIf: Bool?, attached: IBWireAttachedOrders? = nil) -> IBRequest {
        .placeOrder(IBPlaceOrderRequest(
            orderId: 1, contract: IBWireContract(conId: 265_598, symbol: "AAPL", secType: "STK", exchange: "SMART", currency: "USD"),
            order: IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "MKT", whatIf: whatIf), attachedOrders: attached
        ))
    }

    @Test("A preview is an order that says so, and has nothing attached")
    func previews() {
        #expect(Self.order(whatIf: true).effect == .previews)
        #expect(Self.order(whatIf: false).effect == .changes)
        #expect(Self.order(whatIf: nil).effect == .changes)
        #expect(Self.order(whatIf: true, attached: IBWireAttachedOrders()).effect == .changes)
    }

    /// What the other end gets of `requests`, and which of them were kept back.
    private func sent(_ requests: [IBRequest], over connection: IBFrameConnection, to server: MockTransport, _ finish: () async -> Void) async throws -> (Data, [IBRequest: IBSendLockError]) {
        var kept: [IBRequest: IBSendLockError] = [:]
        for request in requests {
            do { try await connection.sendRequest(request, serverVersion: 228) } catch let error as IBSendLockError { kept[request] = error }
        }
        await finish()
        var bytes = Data()
        while let chunk = try await server.receive() { bytes.append(chunk) }
        return (bytes, kept)
    }

    private static let changing = everyKind.filter { $0.effect == .changes }

    @Test("A new connection lets no change out, whatever the switch says", arguments: [true, false])
    func shutFromTheStart(isOn: Bool) async throws {
        let pair = MockTransport.makePair()
        let connection = IBFrameConnection(transport: pair.client, readOnly: IBReadOnlySwitch(isOn: isOn))
        let (bytes, kept) = try await sent(Self.changing, over: connection, to: pair.server) { await pair.client.close() }
        #expect(bytes.isEmpty && kept.count == 7 && kept.values.allSatisfy { $0 == .readOnly })
    }

    @Test("An open lock still asks the switch, and a forced run has one that nobody turns off")
    func theSwitch() async throws {
        for (own, forced) in [(true, false), (false, true), (true, true)] {
            let pair = MockTransport.makePair()
            let readOnly = IBReadOnlySwitch(isOn: own, isForced: forced)
            let connection = IBFrameConnection(transport: pair.client, readOnly: readOnly)
            connection.lock.open()
            if forced { readOnly.set(false) }
            #expect(readOnly.isOn)
            let (bytes, kept) = try await sent(Self.changing, over: connection, to: pair.server) { await pair.client.close() }
            #expect(bytes.isEmpty && kept.count == 7)
        }
    }

    @Test("Reads and previews pass a shut lock; with the switch off and the lock open everything does")
    func whatPasses() async throws {
        let reading = MockTransport.makePair()
        let shut = IBFrameConnection(transport: reading.client)
        let harmless = Self.everyKind.filter { $0.effect == .reads } + [Self.order(whatIf: true)]
        let (bytes, kept) = try await sent(harmless, over: shut, to: reading.server) { await reading.client.close() }
        #expect(!bytes.isEmpty && kept.isEmpty)
        #expect(await shut.traffic.framesOut == harmless.count)

        let trading = MockTransport.makePair()
        let open = IBFrameConnection(transport: trading.client, readOnly: IBReadOnlySwitch(isOn: false))
        open.lock.open()
        let (all, none) = try await sent(Self.changing, over: open, to: trading.server) { await trading.client.close() }
        #expect(!all.isEmpty && none.isEmpty)
    }

    @Test("A connection that was given up lets nothing out, not even a question, and cannot be opened again")
    func ended() async throws {
        let pair = MockTransport.makePair()
        let connection = IBFrameConnection(transport: pair.client, readOnly: IBReadOnlySwitch(isOn: false))
        connection.lock.open()
        connection.lock.end()
        connection.lock.open()
        connection.lock.shut()
        let (bytes, kept) = try await sent(Self.everyKind, over: connection, to: pair.server) { await pair.client.close() }
        #expect(bytes.isEmpty && kept.count == Self.everyKind.count && kept.values.allSatisfy { $0 == .ended })
    }
}
