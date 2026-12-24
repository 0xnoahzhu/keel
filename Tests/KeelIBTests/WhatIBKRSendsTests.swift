import Foundation
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelWire
import Testing

/// A92: what IBKR sends beside the prices, over the broker of IB Gateway and the mock gateway.
@Suite("A92: what IBKR sends beside the prices", .timeLimit(.minutes(2)))
struct WhatIBKRSendsTests {
    private static let apple = BrokerRig.apple
    private static let fund = try! Contract.etf("SPY")

    private func quote(_ contract: Contract, where isIt: @escaping @Sendable (Quote) -> Bool) -> @Sendable (BrokerEvent) -> Quote? {
        { event in
            guard case .quoteUpdated(let id, let quote) = event, id == contract.id, isIt(quote) else { return nil }
            return quote
        }
    }

    // MARK: - Exchanges

    @Test("The exchanges at bid, ask and last come from the letters of IBKR, whatever the book shows")
    func venues() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.setBook("AAPL", bids: [.init(239, 100, "IEX")], asks: [.init(241, 100, "IEX")])
        let first = try await rig.after({ await rig.broker.subscribeQuotes([Self.apple]) }, until: quote(Self.apple) { $0.extras.venues != nil })
        #expect(first.extras.venues?.bid == ["NASDAQ"])
        let second = try await rig.after(
            { await rig.gateway.quote("AAPL", bid: 240, ask: 240.02, bidVenue: "NASDAQ,ARCA", askVenue: "NYSE") },
            until: quote(Self.apple) { $0.extras.venues?.ask == ["NYSE"] }
        )
        #expect(second.extras.venues?.bid == ["NASDAQ", "ARCA"])
        // One map for the code, however many lines and ticks need it.
        #expect(await rig.gateway.requests(named: "SmartComponentsRequest").count == 1)
        // Where there is no price there is no exchange.
        let third = try await rig.after(
            { await rig.gateway.quote("AAPL", bid: nil, ask: 240.02) }, until: quote(Self.apple) { $0.bid == nil && $0.ask == 240.02 }
        )
        #expect(third.extras.venues?.bid == [])
        await rig.end()
    }

    // MARK: - Dividends

    @Test("The next dividend is passed on whenever it comes")
    func dividendLater() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let id = try #require(scenario.instrument("AAPL")?.id)
        scenario.instruments[id]?.dividends = ""
        let rig = try await BrokerRig.connected(scenario)
        let facts = try await rig.broker.contractMetadata(for: Self.apple)
        #expect(facts.dividendReport == nil && facts.dividend == nil, "Nothing said is not \u{201C}none\u{201D}.")
        try await rig.after({ await rig.broker.subscribeQuotes([Self.apple]) }, until: quote(Self.apple) { _ in true })
        rig.clock.advance(by: .seconds(5))
        let came = try await rig.after(
            { await rig.gateway.change("AAPL") { $0.dividends = "0.83,0.92,20270219,0.23" } },
            until: quote(Self.apple) { $0.extras.dividend != nil }
        )
        #expect(came.extras.dividend?.next?.nextExTradeDate == TradeDate(yyyymmdd: "20270219") && came.extras.dividend?.next?.nextAmount == 0.23)
        await rig.end()
    }

    @Test("\u{201C}0.83,0.92,,\u{201D} says that no dividend is expected, and keeps the sum of the next twelve months")
    func noDividend() throws {
        let report = try #require(IBBroker.dividendReport("0.83,0.92,,"))
        #expect(report.next == nil && report.nextTwelveMonths == 0.92 && report.trailingTwelveMonths == 0.83)
        #expect(IBBroker.dividendReport("") == nil && IBBroker.dividendReport("0.83,0.92,soon,0.2") == nil)
    }

    // MARK: - Auction and value of a fund

    @Test("The figures of an auction are asked for while the facts are open, and shown once they come")
    func auction() async throws {
        let rig = try await BrokerRig.connected()
        try await rig.after({ await rig.broker.subscribeQuotes([Self.apple]) }, until: quote(Self.apple) { $0.last != nil })
        #expect(await rig.gateway.requests(named: "MarketDataRequest").allSatisfy { !$0.text("genericTickList").contains("225") })
        await rig.broker.followFigures(of: [Self.apple])
        try await rig.until("the line asks for the auction") {
            await rig.gateway.requests(named: "MarketDataRequest").contains { $0.text("genericTickList").contains("225") }
        }
        // Two zeros are what a Gateway sends outside an auction.
        let none = try await rig.after(
            { await rig.gateway.quote("AAPL", bid: 240, ask: 240.05) }, until: quote(Self.apple) { $0.ask == 240.05 }
        )
        #expect(none.extras.auction == nil)
        let some = try await rig.after(
            { await rig.gateway.change("AAPL") { $0.auction = WireAuction(shares: 2_100_000, price: 243.05, imbalance: 310_000, regulatoryImbalance: 290_000) } },
            until: quote(Self.apple) { $0.extras.auction?.regulatoryImbalance != nil }
        )
        #expect(some.extras.auction == AuctionFigures(matchedShares: 2_100_000, price: 243.05, imbalance: 310_000, regulatoryImbalance: 290_000))
        let asked = await rig.gateway.requests(named: "MarketDataRequest").count, given = await rig.gateway.requests(named: "CancelMarketData").count
        #expect(asked == 2 && given == 1, "It is one line all the same.")
        // The auction is over: IBKR sends the zeros again, and the price it named last belongs to no auction any more.
        let over = try await rig.after({ await rig.gateway.change("AAPL") { $0.auction = nil } }, until: quote(Self.apple) { $0.extras.auction == nil })
        #expect(over.last != nil)
        await rig.end()
    }

    @Test("The value of a fund stands in its quote when IBKR sends it", arguments: [true, false])
    func fundValue(isSent: Bool) async throws {
        var scenario = WireScenarioBuilder.paperDay()
        let id = try #require(scenario.instrument("SPY")?.id)
        scenario.instruments[id]?.indicativeValue = isSent ? 684.11 : nil
        let rig = try await BrokerRig.connected(scenario)
        try await rig.after({ await rig.broker.subscribeQuotes([Self.fund]) }, until: quote(Self.fund) { $0.last != nil })
        await rig.broker.followFigures(of: [Self.fund])
        try await rig.until("the line asks for the value") {
            await rig.gateway.requests(named: "MarketDataRequest").contains { $0.text("genericTickList").contains("577") }
        }
        let after = try await rig.after(
            { await rig.gateway.quote("SPY", bid: 684, ask: 684.03) }, until: quote(Self.fund) { $0.ask == 684.03 && (!isSent || $0.indicativeNAV != nil) }
        )
        #expect(after.indicativeNAV == (isSent ? 684.11 : nil))
        await rig.end()
    }

    @Test("A Gateway that does not know the value of a fund keeps the price: the line goes on without the figures")
    func refusedFigures() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.refusesFundValueTicks = true
        let rig = try await BrokerRig.connected(scenario)
        try await rig.after({ await rig.broker.subscribeQuotes([Self.fund]) }, until: quote(Self.fund) { $0.last != nil })
        await rig.broker.followFigures(of: [Self.fund])
        try await rig.until("the line is asked for a third time, as at first") {
            await rig.gateway.requests(named: "MarketDataRequest").count { $0.group("contract")?.text("symbol") == "SPY" } == 3
        }
        try await rig.after({ await rig.gateway.quote("SPY", bid: 600, ask: 600.03) }, until: quote(Self.fund) { $0.ask == 600.03 })
        await rig.end()
    }

    // MARK: - The cap on a price

    @Test("The cap IBKR puts on the price of an order comes with the order, and 0 takes it away")
    func cap() async throws {
        let rig = try await BrokerRig.connected()
        let order = try await rig.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 5, limitPrice: 200))
        #expect(order.brokerPriceCap == nil)
        let number = try #require(await rig.gateway.book.working.last?.orderId)
        func orders(_ isIt: @escaping @Sendable (Order) -> Bool) -> @Sendable (BrokerEvent) -> Order? {
            { event in
                guard case .orderUpdated(let changed) = event, changed.permId == order.permId, isIt(changed) else { return nil }
                return changed
            }
        }
        let capped = try await rig.after({ await rig.gateway.capPrice(ofOrder: number, at: 181.2) }, until: orders { $0.brokerPriceCap == 181.2 })
        #expect(capped.priceCapSentence == "IBKR capped this order\u{2019}s price at 181.20; it may not fill")
        let free = try await rig.after({ await rig.gateway.capPrice(ofOrder: number, at: 0) }, until: orders { $0.brokerPriceCap == nil })
        #expect(free.priceCapSentence == nil)
        await rig.end()
    }

    // MARK: - Missing depth

    @Test("The sentence under the book names the exchanges whose depth is missing, and nothing else")
    func depth() async throws {
        var scenario = WireScenarioBuilder.paperDay()
        scenario.missingDepth = ["NYSE", "ARCA", "NASDAQ"]
        let listedAtNYSE = try #require(scenario.instruments.values.first { $0.kind == .stock && $0.listing == "NYSE" }?.symbol)
        let rig = try await BrokerRig.connected(scenario)
        await rig.gateway.setBook(
            listedAtNYSE, bids: [.init(99, 100, "IEX"), .init(98.9, 200, "BATS")], asks: [.init(99.1, 100, "BATS"), .init(99.2, 200, "IEX")]
        )
        let contract = try Contract.stock(listedAtNYSE)
        let book = try await rig.after({ await rig.broker.subscribeDepth(contract, rows: 10) }, until: { event -> OrderBookSnapshot? in
            guard case .depthUpdated(_, let book) = event, book.bids.count == 2, book.asks.count == 2, book.note != nil else { return nil }
            return book
        })
        #expect(book.note == "Without the depth of NYSE, ARCA, NASDAQ. Best bid and ask only: 15 more.")
        #expect(Set(book.bids.map(\.marketMaker)) == ["IEX", "BATS"])
        await rig.end()
    }

    // MARK: - Earnings

    private func withEarnings(_ days: Int?, _ minute: Int = 960) -> WireScenario {
        var scenario = WireScenarioBuilder.paperDay()
        let today = scenario.calendar.tradeDate(at: scenario.moment)
        for id in scenario.instruments.keys where scenario.instruments[id]?.kind == .stock {
            let own = scenario.instruments[id]?.symbol == "AAPL"
            scenario.instruments[id]?.earningsAt = own
                ? days.map { today.addingCalendarDays($0).easternDate(minuteOfDay: minute) } : today.addingCalendarDays(40).easternDate(minuteOfDay: 0)
        }
        return scenario
    }

    @Test("The day of the next earnings comes out of the scan, whatever the hour", arguments: [(0, 960), (1, 0), (52, 570), (119, 0), (119, 960)])
    func earnings(day: Int, minute: Int) async throws {
        let scenario = withEarnings(day, minute), today = scenario.calendar.tradeDate(at: scenario.moment)
        let rig = try await BrokerRig.connected(scenario)
        let found = try #require(try await rig.broker.nextEarnings(of: Self.apple))
        #expect(found == EarningsSearch(searchedOn: today, day: today.addingCalendarDays(day)))
        let scans = await rig.gateway.requests(named: "ScannerSubscriptionRequest").compactMap { $0.group("scannerSubscription") }
        #expect(scans.count <= 9 && scans.allSatisfy { ($0.real("abovePrice") ?? 0) > 0 && $0.integer("numberOfRows") == 50 })
        await rig.end()
    }

    @Test("A date behind the four months, no date, an ETF and a Gateway without the scan: no estimate")
    func noEarnings() async throws {
        for scenario in [withEarnings(130), withEarnings(nil), WireScenarioBuilder.paperDay()] {
            let rig = try await BrokerRig.connected(scenario)
            let found = try #require(try await rig.broker.nextEarnings(of: Self.apple))
            #expect(found.day == nil)
            #expect(try await rig.broker.nextEarnings(of: Self.fund) == nil, "A fund has no earnings.")
            await rig.end()
        }
    }

    @Test("Never more than three scans at a time, however many stocks are open")
    func threeAtATime() async throws {
        let scenario = withEarnings(30)
        let stocks = scenario.instruments.values.filter { $0.kind == .stock }.map(\.symbol).sorted().prefix(6)
        #expect(stocks.count == 6)
        let rig = try await BrokerRig.connected(scenario)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for symbol in stocks {
                group.addTask {
                    let found = try await rig.broker.nextEarnings(of: Contract.stock(symbol))
                    #expect(found?.day != nil, "\(symbol)")
                }
            }
            try await group.waitForAll()
        }
        var (open, most) = (0, 0)
        for request in await rig.gateway.requests {
            if request.message.name == "ScannerSubscriptionRequest" { open += 1 }
            if request.message.name == "CancelScannerSubscription" { open -= 1 }
            most = max(most, open)
        }
        #expect(most <= 3 && most > 0, "\(most) at a time")
        await rig.end()
    }

    // MARK: - What the mock gateway answers

    @Test("The second account of a login has a cushion and a leverage of its own")
    func secondAccount() async throws {
        let second: AccountNumber = "DU0000009"
        var scenario = WireScenarioBuilder.paperDay()
        scenario.cashAccounts = [(second.text, 10_000)]
        let rig = try await BrokerRig.connected(scenario)
        let first = try #require(await rig.broker.accountFigures(of: .sample))
        try await rig.broker.showAccount(second)
        let figures = try #require(await rig.broker.accountFigures(of: second))
        #expect(figures.netLiquidation == 10_000 && figures.leverage == 0 && figures.cushion == 1, "\(figures.leverage), \(figures.cushion)")
        #expect(first.leverage > 1 && first.cushion < 1)
        await rig.end()
    }

    @Test("A preview starts from the margin of now: after a fill it is another one")
    func previewAfterFill() async throws {
        let rig = try await BrokerRig.connected()
        let request = BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "LMT", quantity: 1, limitPrice: 200)
        let before = try #require(try await rig.broker.previewOrder(request).initMarginBefore)
        _ = try await rig.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: .buy, orderType: "MKT", quantity: 10))
        try await rig.until("the order is filled") { await rig.gateway.book.fills.contains { $0.shares == 10 } }
        let after = try #require(try await rig.broker.previewOrder(request).initMarginBefore)
        let now = try #require(await rig.gateway.figures.money["InitMarginReq"])
        #expect(after > before && abs(after - now) < 0.01, "\(before), \(after), \(now)")
        await rig.end()
    }

    @Test("The trigger of a trailing buy lies above the market for a stop and below it for an order that is touched")
    func trailingBuys() async throws {
        let rig = try await BrokerRig.connected()
        let last = try #require(await rig.gateway.market.instrument("AAPL")?.quote.last)
        for (type, side, sign) in [("TRAIL", OrderSide.buy, 1.0), ("TRAIL", .sell, -1), ("TRAIL MIT", .buy, -1), ("TRAIL MIT", .sell, 1)] {
            _ = try await rig.broker.placeOrder(BrokerOrderRequest(contract: Self.apple, side: side, orderType: type, quantity: 1, auxPrice: 2))
            let trigger = try #require(await rig.gateway.book.working.last { $0.type == type }?.order.real("trailStopPrice"))
            #expect(abs(trigger - (last + 2 * sign)) < 0.011, "\(type) \(side): \(trigger) at \(last)")
        }
        // The price rises: the trigger of the touched buy follows it and does not run into it.
        await rig.gateway.trade("AAPL", price: last + 1)
        let touched = try #require(await rig.gateway.book.working.first { $0.type == "TRAIL MIT" && $0.isBuy })
        #expect(abs((touched.order.real("trailStopPrice") ?? 0) - (last - 1)) < 0.011)
        await rig.end()
    }
}
