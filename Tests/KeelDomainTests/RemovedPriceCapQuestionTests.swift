import Foundation
@testable import KeelDomain
import Testing

@Suite("KeelDomain G06: a price cap that is taken away")
struct RemovedPriceCapQuestionTests {
    @Test("A change that takes only the cap away is found again in the lists after a broken connection")
    func findsRemovedCap() throws {
        let nvda = try Contract.stock("NVDA")
        let patch = BrokerOrderPatch(removesPriceCap: true)
        #expect(!patch.isEmpty && BrokerOrderPatch().isEmpty && patch != BrokerOrderPatch())
        let before = try Order(orderId: 1, contract: nvda, side: .buy, orderType: "MIDPRICE", totalQuantity: 100, limitPrice: 185)
        let after = try Order(orderId: 1, contract: nvda, side: .buy, orderType: "MIDPRICE", totalQuantity: 100)
        #expect(after.isChanged(since: before, by: patch) == true)
        #expect(before.isChanged(since: before, by: patch) == false)
    }
}
