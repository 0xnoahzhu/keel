import Foundation
import Testing
import KeelDomain
import KeelIB
import KeelMock
import KeelTestSupport
import KeelWire

/// The account of the paper day and of the recorded night, as the client hears it.
@Suite("T12: the account at the mock gateway over the wire", .timeLimit(.minutes(1)))
struct MockGatewayAccountTests {
    private static let account = "DU0000000"

    private func connected(_ scenario: WireScenario = WireScenarioBuilder.paperDay()) async throws -> MockGatewayRig {
        let rig = await MockGatewayRig(scenario)
        try await rig.client.connect()
        _ = try await rig.heard()
        return rig
    }

    private static func values(_ events: [IBEvent], currency: String? = "USD") -> [String: String] {
        var result: [String: String] = [:]
        for case .accountValue(let row) in events where currency == nil || row.currency == currency { result[row.key] = row.value }
        return result
    }

    // MARK: - What the account is worth

    @Test("Account values and the portfolio add up to the net liquidation value")
    func accountUpdates() async throws {
        let rig = try await connected()
        let heard = try await rig.heard { try await rig.client.subscribeAccountUpdates(account: Self.account) }
        let dollars = Self.values(heard)
        #expect(dollars["NetLiquidation"] == "248840.30" && dollars["BuyingPower"] == "382250.00" && dollars["TotalCashValue"] == "-237295.70")
        #expect(dollars["StockMarketValue"] == "487926.20" && dollars["OptionMarketValue"] == "-1790.00")
        #expect(dollars["UnrealizedPnL"] == "27074.20" && dollars["RealizedPnL"] == "412.60")
        #expect(Self.values(heard, currency: "BASE")["CashBalance"] == "-237295.70")
        // A real account shows a second currency although it holds none.
        #expect(Self.values(heard, currency: "EUR")["CashBalance"] == "0.00")
        let plain = Self.values(heard, currency: "")
        #expect(plain["AccountCode"] == Self.account && plain["DayTradesRemaining"] == "3" && plain["Leverage-S"] == "1.97")

        var (worth, unrealized) = (0.0, 0.0)
        var symbols: [String] = []
        for case .portfolioValue(let row) in heard {
            #expect(row.accountName == Self.account)
            symbols.append(row.contract.symbol)
            worth += row.marketValue
            unrealized += try #require(row.unrealizedPNL)
        }
        #expect(symbols == ["NVDA", "AAPL", "MSFT", "META", "SPY", "QQQ", "AMD", "TSLA"], "Seven shares and a short option on TSLA.")
        #expect(abs(worth - 486_136.20) < 0.005 && abs(unrealized - 27_074.20) < 0.005)
        // Shares, option and cash; 20 cents of accrued interest and dividends are the difference.
        #expect(abs(worth - 237_295.70 - 0.20 - 248_840.30) < 0.005)
        #expect(heard.suffix(2).map(\.messageId) == [.acctUpdateTime, .acctDownloadEnd])
        guard case .accountUpdateTime(let time)? = heard.dropLast().last else { return }
        #expect(time.timeStamp == "13:52")
        await rig.end()
    }

    @Test("The summary leaves out what a real one left out, and names the ledger's rows in its own way")
    func summary() async throws {
        let rig = try await connected()
        let asked = ["NetLiquidation", "BuyingPower", "Leverage", "DayTradesRemaining", "PreviousEquityWithLoanValue",
                     "PreviousDayEquityWithLoanValue", "Cushion", "$LEDGER"]
        var reqId: Int32 = 0
        let heard = try await rig.heard { reqId = try await rig.client.subscribeAccountSummary(group: "All", tags: asked.joined(separator: ",")) }
        var rows: [String: IBAccountSummaryEvent] = [:]
        for case .accountSummary(let row) in heard {
            #expect(row.reqId == reqId && row.account == Self.account)
            rows[row.tag] = row
        }
        #expect(rows["NetLiquidation"]?.value == "248840.30" && rows["NetLiquidation"]?.currency == "USD" && rows["Cushion"]?.value == "0.490511")
        for tag in ["Leverage", "DayTradesRemaining", "PreviousEquityWithLoanValue", "PreviousDayEquityWithLoanValue"] {
            #expect(rows[tag] == nil, "\(tag)")
        }
        #expect(rows["$LEDGER-CashBalance"]?.currency == "BASE" && rows["$LEDGER-CashBalance"]?.value == "-237295.70")
        #expect(rows["CashBalance"] == nil)
        #expect(heard.last?.messageId == .accountSummaryEnd)
        await rig.end()
    }

    /// At night the recorded account gave its cushion rounded to 1 while the two figures behind it say 0.754.
    @Test("The recorded cushion")
    func cushion() async throws {
        let rig = try await connected(WireScenarioBuilder.recordedNight())
        let heard = try await rig.heard { try await rig.client.subscribeAccountUpdates(account: Self.account) }
        let dollars = Self.values(heard)
        let excess = try #require(dollars["ExcessLiquidity"].flatMap(Double.init))
        let worth = try #require(dollars["NetLiquidation"].flatMap(Double.init))
        #expect(Self.values(heard, currency: "")["Cushion"] == "1" && abs(excess / worth - 0.754) < 0.0005)
        await rig.end()
    }

    // MARK: - Profit and loss

    @Test("Profit and loss: the parts add up, a price moves them, the realized figure of one position is not given")
    func profits() async throws {
        let rig = try await connected()
        let positions = await rig.gateway.book.positions
        let first = try await rig.heard {
            try await rig.client.subscribePnL(account: Self.account)
            for position in positions { try await rig.client.subscribePnLSingle(account: Self.account, conId: Int32(position.conId)) }
        }
        let total = try #require(first.compactMap { if case .pnl(let profit) = $0 { profit } else { nil } }.first)
        #expect(total.dailyPnL == 5_640.20 && total.unrealizedPnL == 27_074.20 && total.realizedPnL == 412.60)
        let parts = first.compactMap { if case .pnlSingle(let profit) = $0 { profit } else { nil } }
        #expect(parts.count == positions.count && parts.allSatisfy { $0.realizedPnL == nil })
        #expect(abs(parts.reduce(0) { $0 + ($1.unrealizedPnL ?? 0) } - 27_074.20) < 0.005)
        #expect(abs(parts.reduce(0) { $0 + ($1.value ?? 0) } - 486_136.20) < 0.005)
        #expect(abs(parts.reduce(0) { $0 + ($1.dailyPnL ?? 0) } - 5_640.20) < 0.005)

        // One dollar more for AAPL, of which some are held.
        let held = try #require(positions.first { $0.conId == 265_598 }).quantity
        let moved = try await rig.heard { await rig.gateway.trade("AAPL", price: 222.26) }
        let after = try #require(moved.compactMap { if case .pnl(let profit) = $0 { profit } else { nil } }.last)
        #expect(abs((after.dailyPnL ?? 0) - 5_640.20 - NSDecimalNumber(decimal: held).doubleValue) < 0.005)
        #expect(abs((after.unrealizedPnL ?? 0) - 27_074.20 - NSDecimalNumber(decimal: held).doubleValue) < 0.005)
        #expect(after.realizedPnL == 412.60)
        await rig.end()
    }

    @Test("A purchase moves cash, worth, buying power and the day's profit; selling it again leaves the costs")
    func money() async throws {
        let rig = try await connected()
        let coke = IBWireContract(symbol: "KO")
        _ = try await rig.heard {
            try await rig.client.subscribeAccountUpdates(account: Self.account)
            try await rig.client.subscribePnL(account: Self.account)
        }
        let bought = try await rig.heard {
            try await rig.client.send(MockGatewayOrderTests.place(5_000, coke, IBWireOrder(action: "BUY", totalQuantity: 100, orderType: "MKT")))
        }
        #expect(bought.statuses.last?.avgFillPrice == 71.25, "The other side, a cent above the last price.")
        #expect(bought.contains { if case .portfolioValue(let row) = $0 { row.contract.symbol == "KO" && row.position == 100 } else { false } })
        var now = await rig.gateway.figures
        #expect(now.money["TotalCashValue"] == -244_421.70)
        #expect(now.money["NetLiquidation"] == 248_838.30 && now.daily == 5_639.20)
        #expect((now.money["BuyingPower"] ?? 0) < 382_250)

        let sold = try await rig.heard {
            try await rig.client.send(MockGatewayOrderTests.place(5_001, coke, IBWireOrder(action: "SELL", totalQuantity: 100, orderType: "MKT")))
        }
        let report = try #require(sold.compactMap { if case .commissionAndFeesReport(let event) = $0 { event.report } else { nil } }.first)
        let realized = try #require(report.realizedPNL)
        // Two cents of spread for 100 shares, and both commissions.
        #expect(realized < -4 && realized > -4.2)
        now = await rig.gateway.figures
        #expect(now.realized == WireNumber.rounded(412.60 + realized) && now.daily == 5_638.20)
        #expect(now.money["NetLiquidation"] == WireNumber.rounded(248_840.30 + realized))
        #expect(await rig.gateway.book.position(910_000_001) == nil)
        await rig.end()
    }

    // MARK: - Groups, changes and the end of a subscription

    @Test("Positions and account values by group, and new figures from outside")
    func groups() async throws {
        let rig = try await connected()
        let heard = try await rig.heard {
            try await rig.client.send(.reqPositionsMulti(IBPositionsMultiRequest(reqId: 1, account: Self.account)))
            try await rig.client.send(.reqAccountUpdatesMulti(IBAccountUpdatesMultiRequest(reqId: 2, account: Self.account, ledgerAndNLV: false)))
            try await rig.client.send(.reqAccountUpdatesMulti(IBAccountUpdatesMultiRequest(reqId: 3, account: Self.account, ledgerAndNLV: true)))
        }
        let positions = heard.compactMap { if case .positionMulti(let row) = $0 { row } else { nil } }
        #expect(positions.count == 8 && positions.allSatisfy { $0.reqId == 1 && $0.account == Self.account && $0.modelCode.isEmpty })
        #expect(positions.first { $0.contract.secType == "OPT" }.map { $0.contract.conId == 767_929_910 && $0.position ?? 0 < 0 } == true)
        let values = heard.compactMap { if case .accountUpdateMulti(let row) = $0 { row } else { nil } }
        #expect(values.contains { $0.reqId == 2 && $0.key == "AccountType" } && !values.contains { $0.reqId == 3 && $0.key == "AccountType" })
        #expect(values.contains { $0.reqId == 3 && $0.key == "NetLiquidationByCurrency" && $0.value == "248840.30" })

        let changed = try await rig.heard {
            await rig.gateway.setAccount(money: ["ExcessLiquidity": 900], plain: ["DayTradesRemaining": "0"])
        }
        let news = changed.compactMap { if case .accountUpdateMulti(let row) = $0 { row } else { nil } }.filter { $0.reqId == 2 }
        #expect(news.contains { $0.key == "ExcessLiquidity" && $0.value == "900.00" } && news.contains { $0.key == "DayTradesRemaining" && $0.value == "0" })
        await rig.end()
    }

    @Test("After the end of a subscription nothing comes any more")
    func farewell() async throws {
        let rig = try await connected()
        _ = try await rig.heard {
            try await rig.client.subscribePositions()
            try await rig.client.subscribeAccountUpdates(account: Self.account)
        }
        #expect(await rig.gateway.openLines == ["positions", "account"])
        let left = try await rig.heard {
            try await rig.client.send(.cancelPositions)
            try await rig.client.unsubscribeAccountUpdates(account: Self.account)
        }
        #expect(left.errors.map(\.errorCode) == [2_100])
        #expect(await rig.gateway.openLines == [])
        let after = try await rig.heard { await rig.gateway.fill(orderId: 4_188, price: 140) }
        #expect(after.map(\.messageId) == [.executionData, .openOrder, .orderStatus, .commissionAndFeesReport])
        await rig.end()
    }

    @Test("Read-Only: orders, cancels and finished orders are refused with 321, looking stays allowed")
    func readOnly() async throws {
        let rig = try await connected()
        await rig.gateway.setReadOnly(true)
        let heard = try await rig.heard {
            // After the first refusal the client keeps back what changes: here all of it has left before the first answer.
            await rig.gateway.hang()
            try await rig.client.send(MockGatewayOrderTests.place(
                5_000, MockGatewayOrderTests.apple, IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "MKT")
            ))
            try await rig.client.send(.cancelOrder(IBCancelOrderRequest(orderId: 4_102)))
            try await rig.client.send(.reqGlobalCancel(IBGlobalCancelRequest()))
            try await rig.client.send(.reqCompletedOrders(IBCompletedOrdersRequest()))
            try await rig.client.send(.reqPositions)
            await rig.gateway.waitForRequest("PositionsRequest")
            await rig.gateway.resume()
        }
        #expect(heard.errors.map { [$0.id, $0.errorCode] } == [[5_000, 321], [4_102, 321], [-1, 321], [-1, 321]])
        #expect(heard.positions.count == 8)
        #expect(await rig.gateway.book.working.count == 4)
        await rig.end()
    }
}
