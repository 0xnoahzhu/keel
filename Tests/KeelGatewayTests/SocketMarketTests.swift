import Foundation
import Testing
import KeelDomain
import KeelGateway

@Suite("H01: the broker over a real Gateway, as it is made")
struct SocketMarketTests {
    @Test("It is made without connecting anything")
    func nothingIsConnected() async {
        let broker = GatewayMarket.broker(
            place: GatewayPlace(host: "gateway.test", port: 9, clientId: 41), isReadOnly: true, isForced: false, autoReconnect: false,
            clock: TestClock(), log: .silent
        )
        #expect(await broker.connectionState() == .disconnected)
        #expect(await broker.gatewayInfo().host == "gateway.test")
    }
}
