import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate

/// `A75`: one figure in every place that shows it, and IBKR's figure in front of Keel's own.
@Suite("KeelCore A75: numbers and time")
@MainActor
struct NumbersAndTimeTests {
    typealias Fixture = TradingFixture

    private func reviewed(_ preview: OrderWhatIfPreview) throws -> OrderReviewViewModel {
        var ticket = try Fixture.ticket()
        ticket.type("184.00", in: .limitPrice)
        var review = OrderReviewViewModel.order(in: ticket, workingOrders: [])
        review.receive(preview: preview)
        return review
    }

    @Test("NUM-1: IBKR's commission stands in both places of the review, and is not called Keel's")
    func commissionOfIBKR() throws {
        let review = try reviewed(OrderWhatIfPreview(commission: 1.791361))
        let cell = try #require(review.impactCells.first { $0.id == "commission" })
        #expect(cell.value.contains("1.79"))
        #expect(!cell.detail.contains("Keel"))
        #expect(review.preview.lines.first { $0.id == "commission" }?.value.contains("1.79") == true)
    }

    @Test("NUM-2: the buying power after an order comes from IBKR's preview, and is a dash when it holds nothing for it")
    func buyingPowerOfIBKR() throws {
        func after(_ preview: OrderWhatIfPreview) throws -> String {
            try #require(try reviewed(preview).impactCells.first { $0.id == "buyingPower" }).value
        }
        // 100,000 are available and buy 400,000: four times what the order takes.
        #expect(try after(OrderWhatIfPreview(initMarginChange: 20_000)).contains("320,000"))
        #expect(try after(OrderWhatIfPreview(initMarginChange: 0, equityWithLoanChange: -5_000)).contains("380,000"))
        #expect(try after(OrderWhatIfPreview(commission: 1)).contains(KeelFormat.emDash))
    }

    @Test("NUM-8: the preview of a working order and the order window name the same commission")
    func previewOfAnOrder() async throws {
        let clock = TestClock()
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let order = try #require(store.liveOpenOrders.first {
            $0.contract.kind == .stock && $0.comboLegs.isEmpty && $0.limitPrice != nil
        })
        store.selectPortfolioTab(.orders)
        store.setSelection(.order(id: order.id))
        store.openPeek()
        let rows = store.peekPanelViewModel().detailGroups.flatMap(\.rows)
        let commission = try #require(rows.first { $0.id == "dif-comm" })
        let rest = (order.totalQuantity - order.filledQuantity).wholeShares
        let own = OrderEstimates.stockCommission(shares: rest, price: try #require(order.limitPrice), side: order.side)
        let words = String(describing: commission)
        #expect(commission.label == "Commission, Keel est.")
        #expect(words.contains(KeelFormat.decimal(own.low, decimals: 2)) && words.contains(KeelFormat.decimal(own.high, decimals: 2)))
        await store.shutdown()
    }

    @Test("NUM-6: the order window and Portfolio count the same days on an evening and at a weekend", arguments: [
        TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 21, minute: 0),
        TradeDate(year: 2026, month: 12, day: 5).easternDate(hour: 12, minute: 0)
    ])
    func sameDays(now: Date) throws {
        let call = try Fixture.call()
        let expected = try #require(TradeDate(yyyymmdd: "20261211")).calendarDays(from: EasternWallTime(date: now).calendarDate)
        let ticket = try Fixture.ticket(
            environment: Fixture.environment(call, quote: Fixture.optionQuote(), now: now)
        )
        let words = TradingPhrases(localizer: Localizer(language: .english), now: now).daysLeft(expected)
        #expect(String(describing: ticket.header).contains(words), "\(words) is not in \(ticket.header)")
        let rows = PortfolioCalculator.positionRows(
            positions: [try Position(contract: call, quantity: 1, averagePrice: 5)], quotesBySymbol: [:],
            referenceTradeDate: SessionSchedule.usEquities.tradeDate(at: now), now: now
        )
        #expect(rows.first?.daysToExpiry == expected)
    }

    @Test("NUM-4: the order window says at once that a time is over, or that the order ends before it")
    func timesInTheWindow() throws {
        var ticket = try Fixture.ticket(environment: Fixture.environment(now: Fixture.eastern(2026, 12, 9, 14)))
        ticket.type("184.00", in: .limitPrice)
        ticket.type("9:30 PM", in: .goodAfterTime)
        #expect(ticket.commit(.goodAfterTime) == true)
        #expect(ticket.hours.status.contains("choose GTC"))
        ticket.chooseTimeInForce(.gtc)
        #expect(!ticket.hours.status.contains("choose GTC"))

        var chinese = try Fixture.ticket(environment: Fixture.environment(now: Fixture.eastern(2026, 12, 9, 14), language: .simplifiedChinese))
        chinese.type("9:30 PM", in: .goodAfterTime)
        #expect(chinese.commit(.goodAfterTime) == true)
        // "... has ended before 9:30 PM Eastern: to wait until then, choose GTC."
        #expect(chinese.hours.status.contains("9:30 PM") && chinese.hours.status.hasSuffix("\u{8BF7}\u{9009} GTC\u{3002}"))
    }

    @Test("NUM-X4: a sum without any figure is a dash, one with a part missing has a mark and says how many are not in it")
    func sumsWithGaps() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        let headers = store.portfolioViewModelImmediate().positionsTab.headers
        func dayCell(missing: Int, of count: Int, sum: Double) throws -> PortfolioPositionCellViewModel {
            let totals = PortfolioTotals(
                count: count, marketValue: 1, stockValue: 1, optionValue: 0, costBasis: 1, dayPnL: sum, unrealizedPnL: 1,
                percentOfNetLiquidation: 1, betaWeightedDelta: 1, estimatedMaintenanceMargin: 1, missing: missing == 0 ? [:] : [.dayPnL: missing]
            )
            let row = store.buildTotalsRow(
                id: "total", kind: .groupSubtotal, underlyingSymbol: "", title: "Total", totals: totals, scenarioPnL: nil, headers: headers, isFrozen: false
            )
            return try #require(row.cells.first { $0.text.contains("400.00") || $0.text == KeelFormat.emDash })
        }
        let unknown = try dayCell(missing: 2, of: 2, sum: 0)
        #expect(unknown.text == KeelFormat.emDash && unknown.tone == .neutral)
        let partly = try dayCell(missing: 1, of: 2, sum: 400)
        #expect(partly.text == "* +400.00" && partly.tooltip == "One position has no figure yet and is not in this sum.")
        #expect(try dayCell(missing: 2, of: 3, sum: 400).tooltip == "2 positions have no figure yet and are not in this sum.")
        let whole = try dayCell(missing: 0, of: 2, sum: 400)
        #expect(whole.text == "+400.00" && whole.tooltip == nil)
        await store.shutdown()
    }
}
