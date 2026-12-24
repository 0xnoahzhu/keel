import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain

/// `A75`: commission, buying power and the position after a fill, with the numbers of `READ-1.md` (NUM-1, NUM-2, NUM-3, NUM-10).
struct OrderEstimatesTests {
    private func account(buyingPower: Double, available: Double) throws -> AccountFigures {
        try AccountFigures(
            accountId: AccountNumber("DU0000000"), mode: .paper, currency: "USD", netLiquidation: 100_000, dayPnL: 0, unrealizedPnL: 0,
            realizedPnL: 0, excessLiquidity: available, buyingPower: buyingPower, initialMargin: 0, maintenanceMargin: 0, cash: available,
            stockMarketValue: 0, optionMarketValue: 0, equityWithLoan: 100_000, availableFunds: available, leverage: 1, accruedDividends: 0,
            accruedInterest: 0, sma: 0, cushion: 1, dayTradesRemaining: -1
        )
    }

    private func limit(_ contract: Contract, _ side: OrderSide, _ quantity: Int, at price: Double) -> OrderDraft {
        OrderDraft(contract: contract, side: side, orderType: "LMT", quantity: quantity, limitPrice: price)
    }

    @Test("The commission range holds what the two recorded fills cost, to the cent")
    func recordedFills() {
        let sale = OrderEstimates.stockCommission(shares: 100, price: 384.01, side: .sell)
        #expect(sale.low <= 1.79 && 1.79 <= sale.high)
        let one = OrderEstimates.stockCommission(shares: 1, price: 145.58, side: .buy)
        #expect(one.low == 0.35 && one.high == 1.00)
        let thousand = OrderEstimates.stockCommission(shares: 1_000, price: 384.01, side: .sell)
        #expect(thousand.low < 12.91 && 12.91 < thousand.high)
        // One percent of the amount is the most, and nothing costs nothing.
        #expect(OrderEstimates.stockCommission(shares: 10, price: 0.50, side: .buy).low == 0.05)
        #expect(OrderEstimates.stockCommission(shares: 0, price: 10, side: .buy) == .none)
    }

    @Test("Bought options take their premium from the available funds, and the buying power falls by four times that")
    func boughtOptions() throws {
        let margin = try account(buyingPower: 100_000, available: 25_000)
        let call = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call)
        let ten = TicketCalculator.evaluate(limit(call, .buy, 10, at: 5), quote: nil, account: margin, now: SampleDay.now)
        #expect(ten.buyingPowerAfter == 80_000)
        #expect(!ten.problems.contains(TicketCalculator.insufficientBuyingPowerMessage))
        let dear = TicketCalculator.evaluate(limit(call, .buy, 10, at: 30), quote: nil, account: margin, now: SampleDay.now)
        #expect(dear.buyingPowerAfter == -20_000)
        #expect(dear.problems.contains(TicketCalculator.insufficientBuyingPowerMessage))
    }

    @Test("A cash account pays every share in full, and what a margin account can buy falls by its own factor")
    func cashAndMargin() throws {
        let cash = try account(buyingPower: 10_000, available: 10_000)
        let tesla = try Contract.stock("TSLA")
        let order = TicketCalculator.evaluate(limit(tesla, .buy, 25, at: 360), quote: nil, account: cash, now: SampleDay.now)
        #expect(order.buyingPowerAfter == 1_000)
        #expect(!order.problems.contains(TicketCalculator.insufficientBuyingPowerMessage))
        #expect(OrderEstimates.stockMarginChange(contract: tesla, side: .buy, held: 0, quantity: 25, price: 360, account: cash) == 9_000)
        let margin = try account(buyingPower: 100_000, available: 25_000)
        #expect(OrderEstimates.stockMarginChange(contract: tesla, side: .buy, held: 0, quantity: 25, price: 360, account: margin) == 3_600)
    }

    @Test("IBKR's preview gives the buying power: equity and margin together, and nothing when it sent neither")
    func afterThePreview() throws {
        let margin = try account(buyingPower: 100_000, available: 25_000)
        func after(_ preview: OrderWhatIfPreview) -> Double? { OrderEstimates.buyingPower(of: margin, after: preview) }
        #expect(after(OrderWhatIfPreview(initMarginChange: 0, equityWithLoanChange: -5_000)) == 80_000)
        #expect(after(OrderWhatIfPreview(initMarginChange: 20_000)) == 20_000)
        #expect(after(OrderWhatIfPreview(initMarginBefore: 1_000, initMarginAfter: 21_000)) == 20_000)
        #expect(after(OrderWhatIfPreview(commission: 1)) == nil)
    }

    @Test("Without available funds there is no figure, and an order that needs some is still too large")
    func nothingAvailable() throws {
        let empty = try account(buyingPower: 0, available: 0)
        #expect(OrderEstimates.buyingPowerFactor(empty) == nil)
        let order = TicketCalculator.evaluate(
            limit(try Contract.stock("TSLA"), .buy, 1, at: 360), quote: nil, account: empty, now: SampleDay.now
        )
        #expect(order.buyingPowerAfter == nil)
        #expect(order.problems.contains(TicketCalculator.insufficientBuyingPowerMessage))
    }

    @Test("A fill that turns the position begins a new average, one that closes it has none")
    func positionAfterAFill() {
        func after(_ quantity: Decimal) -> ProjectedPosition {
            OrderEstimates.position(held: 100, averagePrice: 340, side: .sell, quantity: quantity, price: 330)
        }
        #expect(after(300) == ProjectedPosition(quantity: -200, averagePrice: 330))
        #expect(after(100) == ProjectedPosition(quantity: 0, averagePrice: 0))
        #expect(after(50) == ProjectedPosition(quantity: 50, averagePrice: 340))
        #expect(OrderEstimates.position(held: 100, averagePrice: 340, side: .buy, quantity: 100, price: 330).averagePrice == 335)
    }
}
