import Testing
import KeelDomain

@Suite("KeelDomain G01 — whose order it is")
struct OrderOwnershipTests {
    @Test("An order is Keel's by its client number, and only with an order number", arguments: [
        (0, 12, 0, true), (0, 0, 0, false), (7, 12, 7, true), (0, 12, 7, false), (0, 0, 7, false), (7, 12, 0, false)
    ])
    func ownership(_ client: Int, _ number: Int, _ own: Int, _ isKeels: Bool) throws {
        let order = try Order(
            id: "a", orderId: number, clientId: client, contract: try Contract.stock("AAPL"), side: .buy, orderType: "MKT", totalQuantity: 1
        )
        #expect(order.isPlacedByKeel(clientId: own) == isKeels)
    }
}
