import Foundation
import Testing
@testable import KeelDomain

/// One format for prices (`PLAN.md` G05). Since `A115` two decimals from a dollar on: "For amounts it is enough to show two decimals." (the
/// owner, 2026-12-24)
@Suite("KeelDomain G05: prices as they are")
struct PriceFormatTests {
    @Test("Two decimals; four below a dollar", arguments: [
        (184.35, "184.35"), (184.355, "184.36"), (184.3, "184.30"), (0.4567, "0.4567"), (0.45, "0.4500"), (0.9999, "0.9999"), (1, "1.00"),
        (6_083.27, "6,083.27"), (2_890.25, "2,890.25"), (0, "0.00"), (-1.2, "\u{2212}1.20"), (-0.45, "\u{2212}0.4500"),
        // What is left of a binary fraction is not a part of the price.
        (184.35000001, "184.35"), (0.1 + 0.2 + 184, "184.30"), (184.35499999999, "184.36"), (0.99996, "1.00")
    ])
    func price(value: Double, text: String) {
        #expect(KeelFormat.price(value) == text)
    }

    /// The option chain has always written them so; Portfolio, the preview and the order window said 0.4500 (`PLAN.md` G06).
    @Test("An option has two decimals below a dollar too, and more only when its price has more", arguments: [
        (0.45, "0.45"), (0.05, "0.05"), (0.455, "0.455"), (0.4567, "0.4567"), (4.55, "4.55"), (4.555, "4.56"), (0.1 + 0.2, "0.30"), (0, "0.00")
    ])
    func option(value: Double, text: String) {
        #expect(KeelFormat.price(value, isOption: true) == text)
        #expect(value > 1 || KeelFormat.price(value, isOption: true) == text)
    }

    @Test("Title, sentence and warnings of an order for an option below a dollar")
    func optionWords() throws {
        let contract = try Contract.option(underlying: "PNNY", expiry: "20270115", strike: 5, right: .call)
        let order = try Order(
            orderId: 8, contract: contract, side: .sell, orderType: "STP LMT", totalQuantity: 3, limitPrice: 0.4, auxPrice: 0.45, tif: .gtc
        )
        let words = OrderDescriber.describe(order, context: context)
        #expect(words.title == "Sell stop limit 0.40")
        #expect(words.sentence.contains("stop 0.45, then limit 0.40"), "\(words.sentence)")
    }

    @Test("What is not known is a dash")
    func unknown() {
        for text in [KeelFormat.price(nil), KeelFormat.price(.nan), KeelFormat.price(.infinity), KeelFormat.priceDistance(nil)] {
            #expect(text == KeelFormat.emDash)
        }
    }

    @Test("An average cost is a price like any other")
    func average() {
        #expect(KeelFormat.price(176.2033) == "176.20")
        #expect(KeelFormat.price(0.4567) == "0.4567")
        #expect(KeelFormat.price(1.00333) == "1.00")
    }

    @Test("A trail and an offset have four decimals only when they have more than cents", arguments: [
        (0.005, "0.0050"), (0.1, "0.10"), (3.69, "3.69"), (0, "0.00"), (0.0001, "0.0001"), (2.125, "2.13")
    ])
    func distance(value: Double, text: String) {
        #expect(KeelFormat.priceDistance(value) == text)
        #expect(OrderDescriber.formatTrailingDistance(.amount(value)) == text)
    }

    // MARK: - Words of an Order

    private func order(
        _ type: String, limit: Double? = nil, aux: Double? = nil, start: Double? = nil, conditions: [OrderConditionSpec] = [], cancels: Bool = false,
        status: IBOrderStatus = .submitted
    ) throws -> Order {
        try Order(
            orderId: 7, contract: .stock("PNNY", conId: 77, name: "Penny Works", minTick: 0.0001), side: .sell, orderType: type, totalQuantity: 100,
            limitPrice: limit, auxPrice: aux, trailStopPrice: start, tif: .gtc, conditions: conditions, conditionsCancelOrder: cancels, status: status
        )
    }

    private let context = OrderDescriptionContext(
        quote: Quote(symbol: "PNNY", last: 0.4567, bid: 0.4566, ask: 0.4568, previousClose: 0.45),
        now: TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 13, minute: 52)
    )

    @Test("Title, sentence and rows of the review of an order below a dollar")
    func words() throws {
        let stop = OrderDescriber.describe(try order("STP", aux: 0.4321), context: context)
        #expect(stop.title == "Sell stop 0.4321")
        #expect(stop.sentence.contains("stop 0.4321,"), "\(stop.sentence)")
        #expect(stop.chip.hasSuffix("0.4321") && stop.tileFootLabel == "Stop 0.4321")
        let trail = OrderDescriber.describe(try order("TRAIL", aux: 0.005, start: 0.4517), context: context)
        #expect(trail.title == "Sell trailing stop 0.0050")
        #expect(trail.sentence.contains("trailing stop 0.0050 behind (now 0.4517)"), "\(trail.sentence)")
        let limit = OrderDescriber.describe(try order("LMT", limit: 184.355), context: context)
        #expect(limit.title == "Sell limit 184.36")

        let draft = OrderDraft(
            contract: try .stock("PNNY", conId: 77, name: "Penny Works", minTick: 0.0001), side: .sell, orderType: "STP LMT", quantity: 100,
            limitPrice: 0.4301, stopPrice: 0.4321, tif: .gtc
        )
        let rows = OrderDescriber.reviewRows(draft, context: context).map { "\($0.label): \($0.value)" }
        #expect(rows.contains { $0.hasPrefix("Stop: 0.4321, ") && $0.hasSuffix("the last price (0.4567)") }, "\(rows)")
        #expect(rows.contains("Then: a limit order at 0.4301"), "\(rows)")
    }

    @Test("A condition that cancels the order does not hold it: the note says what does, and the sentence says cancel if")
    func cancelIf() throws {
        let condition = OrderConditionSpec(kind: .price, operator: .above, symbol: "SPY", threshold: 612.4)
        let held = OrderDescriber.describe(try order("STP", aux: 0.4321, conditions: [condition], status: .preSubmitted), context: context)
        #expect(held.stateNote == "Held at IB until SPY is above 612.40")
        #expect(held.sentence.hasSuffix("only if SPY is above 612.40"))
        let cancels = OrderDescriber.describe(
            try order("STP", aux: 0.4321, conditions: [condition], cancels: true, status: .preSubmitted), context: context
        )
        #expect(cancels.stateNote == "Working \u{00B7} held at IB until 0.4321 trades")
        #expect(cancels.sentence.hasSuffix("cancel if SPY rises above 612.40"))
        let limit = OrderDescriber.describe(
            try order("LMT", limit: 0.5, conditions: [condition], cancels: true, status: .preSubmitted), context: context
        )
        #expect(!limit.stateNote.contains("until"), "\(limit.stateNote)")
        #expect(limit.stateNote == limit.state)
    }

    @Test("A figure is rounded by the digits it is written with, a half up, and has its commas: the same as with a Decimal")
    func roundsLikeADecimal() {
        func exact(_ value: Double, _ decimals: Int) -> String {
            var source = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")) ?? 0, rounded = Decimal()
            NSDecimalRound(&rounded, &source, decimals, .plain)
            let style = Decimal.FormatStyle(locale: Locale(identifier: "en_US")).precision(.fractionLength(decimals))
            return rounded.formatted(style)
        }
        var random = SystemRandomNumberGenerator()
        var values: [Double] = [0, 0.005, 0.0049, 1.005, 9.995, 99.995, 999.995, 999_999.999, 1_234_567.891, 0.5, 2.675, 1e15, 0.0001, 12_345_678.905]
        for size in [0.01, 1, 100, 10_000, 1e7, 1e10] {
            for _ in 0..<200 {
                let value = Double.random(in: 0..<size, using: &random)
                values += [value, (value * 100).rounded() / 100, (value * 1000).rounded() / 1000, value.rounded()]
            }
        }
        for value in values {
            for decimals in [0, 1, 2, 4] { #expect(KeelFormat.decimal(value, decimals: decimals) == exact(value, decimals), "\(value) with \(decimals)") }
        }
        #expect(KeelFormat.decimal(1e-7, decimals: 2) == "0.00" && KeelFormat.decimal(1e17, decimals: 0) == "100,000,000,000,000,000")
        #expect(KeelFormat.signed(-0.004, decimals: 2) == "0.00" && KeelFormat.signed(-1_234.5, decimals: 2) == "\u{2212}1,234.50")
    }
}
