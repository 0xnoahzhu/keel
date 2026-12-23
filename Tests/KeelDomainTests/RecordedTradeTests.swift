import Foundation
import KeelDomain
import Testing

@Suite("KeelDomain A41 — a trade of the history")
struct RecordedTradeTests {
    private let day = TradeDate(year: 2026, month: 7, day: 7)

    private func trade(
        _ quantity: Decimal, contract: RecordedContract = RecordedContract(symbol: "NVDA"), profit: Decimal? = nil, codes: [String] = [], number: Int = 1
    ) -> RecordedTrade {
        RecordedTrade(
            account: "DU0000000", contract: contract, time: day.easternDate(hour: 10, minute: 0), tradeDate: day, signedQuantity: quantity,
            price: 10, amount: -quantity * 10, commission: -1, realizedProfit: profit, codes: codes, number: number
        )
    }

    @Test("Side and quantity come from the sign")
    func side() {
        #expect(trade(3).side == .buy && trade(3).quantity == 3)
        #expect(trade(-3).side == .sell && trade(-3).quantity == 3)
    }

    @Test("Only an option has an end")
    func ends() {
        let option = RecordedContract(symbol: "NVDA", option: .init(expiry: day, strike: 200, right: .call))
        #expect(trade(1, contract: option, codes: ["C", "Ep"]).optionEnd == .expired)
        #expect(trade(1, contract: option, codes: ["A", "C"]).optionEnd == .assigned)
        #expect(trade(1, contract: option, codes: ["C", "Ex"]).optionEnd == .exercised)
        #expect(trade(1, contract: option, codes: ["C"]).optionEnd == nil)
        #expect(trade(1, codes: ["A", "O"]).optionEnd == nil)
    }

    @Test("The same contract by its number or by a name, and never a share and its option")
    func sameContract() {
        let old = RecordedContract(symbol: "OLD", conId: 9)
        let both = RecordedContract(symbol: "NEW", names: ["OLD", "NEW"])
        #expect(old.isSame(as: RecordedContract(symbol: "NEW", conId: 9)))
        #expect(old.isSame(as: both) && both.isSame(as: old))
        #expect(!old.isSame(as: RecordedContract(symbol: "NEW")))
        #expect(!old.isSame(as: RecordedContract(symbol: "OLD", option: .init(expiry: day, strike: 5, right: .put))))
    }

    @Test("Alike in everything, but not the same one")
    func alike() {
        #expect(trade(3).isSame(as: trade(3, number: 2)))
        #expect(trade(3).id != trade(3, number: 2).id)
        #expect(trade(3).id == trade(3, profit: 4, codes: ["C"]).id, "what IBKR corrects does not make another trade")
        #expect(!trade(3).isSame(as: trade(-3)))
    }

    @Test("The contract to ask the broker about, when there is one")
    func contract() {
        #expect(RecordedContract(symbol: "BRK B", conId: 7).contract?.conId == 7)
        let option = RecordedContract(symbol: "NVDA", option: .init(expiry: day, strike: Decimal(string: "182.5") ?? 0, right: .put))
        #expect(option.contract?.id == "NVDA-20260707-182.5-P")
        #expect(RecordedContract(symbol: "SPX", option: .init(expiry: day, strike: 6_000, right: .put)).contract == nil)
        #expect(RecordedContract(symbol: "123.CVR.X").contract == nil)
    }
}
