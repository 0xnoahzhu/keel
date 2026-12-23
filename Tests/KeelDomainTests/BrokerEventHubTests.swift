import Foundation
import Testing
@testable import KeelDomain
import KeelTestSupport

@Suite("KeelDomain T21 — BrokerEventHub, Initial State Replay, Slow-Reader Coalescing, and Raw Values")
struct BrokerEventHubTests {

    private static func makeSampleAccount(dayPnL: Double = 5_640.20, unrealizedPnL: Double = 27_074.20) throws -> AccountFigures {
        try AccountFigures(
            accountId: "DU0000000",
            mode: .paper,
            currency: "USD",
            netLiquidation: 248_840.30,
            dayPnL: dayPnL,
            unrealizedPnL: unrealizedPnL,
            realizedPnL: 412.60,
            excessLiquidity: 122_059.00,
            buyingPower: 382_250.00,
            initialMargin: 153_278.00,
            maintenanceMargin: 126_782.00,
            cash: -237_295.70,
            stockMarketValue: 487_926.20,
            optionMarketValue: -1_790.00,
            equityWithLoan: 248_840.50,
            availableFunds: 95_562.50,
            leverage: 1.97,
            accruedDividends: 42.18,
            accruedInterest: -42.38,
            sma: 96_410.00,
            cushion: 0.49,
            dayTradesRemaining: 3,
            dayTradesRemainingWindow: [3, 3, 4, 4],
            asOfLabel: "1:50 PM",
            asOfTimestamp: TestClock.canonicalNow.addingTimeInterval(-120),
            lookAhead: MarginLookAhead(
                atLabel: "4:00 PM",
                initialMargin: 168_410.00,
                maintenanceMargin: 131_940.00,
                excessLiquidity: 116_900.30,
                availableFunds: 80_430.50
            ),
            postExpiration: PostExpirationOutlook(
                expiryLabel: "Dec 18",
                expiryDate: TradeDate(year: 2026, month: 12, day: 18),
                margin: 117_180.00,
                excessLiquidity: 131_660.30
            )
        )
    }

    @Test("Late caller of subscribe() receives current connection, gateway info, account, positions, and orders first with zero gap")
    func lateSubscriberReceivesFoldedCurrentStateFirst() async throws {
        let nvda = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp")
        let initialAccount = try Self.makeSampleAccount()
        let initialPos = try Position(
            id: "NVDA",
            accountId: "DU0000000",
            contract: nvda,
            quantity: 600,
            averagePrice: 176.20,
            marketPrice: 184.35,
            previousClose: 178.39,
            dayPnL: 3_295.00,
            unrealizedPnL: 4_890.00
        )
        let workingOrder = try Order(
            id: "o1",
            orderId: 4_021,
            accountId: "DU0000000",
            contract: nvda,
            side: .sell,
            orderType: "LMT",
            totalQuantity: 100,
            limitPrice: 195.00,
            tif: .gtc,
            status: .submitted
        )

        let hub = BrokerEventHub()

        // Publish state transitions BEFORE any late subscriber attaches.
        let farms = [BrokerDataFarmStatus(name: "usfarm", connectivity: .connected, statusCode: 2_104)]
        let conn: BrokerConnectionState = .connected(
            accountId: "DU0000000",
            mode: .paper,
            serverVersion: 228,
            readOnly: true,
            farms: farms
        )
        let gw = GatewayInfoSnapshot(isReadOnlyAPI: true, farms: farms)
        hub.publish([
            .connectionChanged(conn),
            .gatewayInfoUpdated(gw),
            .accountUpdated(initialAccount),
            .positionsUpdated(accountId: .sample, positions: [initialPos]),
            .ordersSnapshot(accountId: .sample, open: [workingOrder], completed: [])
        ])

        // Fold incremental P&L, budget, and order fill updates into the hub before the late caller arrives.
        let updatedBudget = BrokerDataBudget(marketDataLinesUsed: 4, liveBarStreamsUsed: 1)
        let filledOrder = try Order(
            id: "o1",
            orderId: 4_021,
            accountId: "DU0000000",
            contract: nvda,
            side: .sell,
            orderType: "LMT",
            totalQuantity: 100,
            filledQuantity: 100,
            limitPrice: 195.00,
            averageFillPrice: 195.00,
            tif: .gtc,
            status: .filled
        )
        hub.publish([
            .dataBudgetUpdated(updatedBudget),
            .accountPnLUpdated(accountId: .sample, pnl: LiveAccountPnLUpdate(dayPnL: 6_120.20, unrealizedPnL: 27_554.20)),
            .positionPnLUpdated(accountId: .sample, positionId: "NVDA", marketPrice: 185.15, dayPnL: 3_775.00, unrealizedPnL: 5_370.00, realizedPnL: nil),
            .orderUpdated(filledOrder)
        ])

        // Now a late caller subscribes, and one live quote arrives immediately afterward.
        let lateStream = hub.subscribe()
        let postSubscribeQuote = Quote(symbol: "NVDA", last: 185.20, bid: 185.19, ask: 185.21)
        hub.publish(.quoteUpdated(contractId: nvda.id, quote: postSubscribeQuote))

        var received: [BrokerEvent] = []
        for await event in lateStream {
            received.append(event)
            if received.count == 6 {
                break
            }
        }

        #expect(received.count == 6)
        #expect(received[0] == .connectionChanged(conn))
        if case .gatewayInfoUpdated(let replayedGw) = received[1] {
            #expect(replayedGw.isReadOnlyAPI)
            #expect(replayedGw.budget.marketDataLinesUsed == 4)
            #expect(replayedGw.budget.liveBarStreamsUsed == 1)
        } else {
            Issue.record("Expected .gatewayInfoUpdated at index 1.")
        }

        if case .accountUpdated(let replayedAcct) = received[2] {
            #expect(replayedAcct.dayPnL == 6_120.20)
            #expect(replayedAcct.unrealizedPnL == 27_554.20)
        } else {
            Issue.record("Expected .accountUpdated at index 2.")
        }

        if case .positionsUpdated(_, let replayedPos) = received[3] {
            #expect(replayedPos.count == 1)
            #expect(replayedPos[0].marketPrice == 185.15)
            #expect(replayedPos[0].dayPnL == 3_775.00)
        } else {
            Issue.record("Expected .positionsUpdated at index 3.")
        }

        if case .ordersSnapshot(_, let open, let completed) = received[4] {
            #expect(open.isEmpty)
            #expect(completed.map(\.id) == ["o1"])
        } else {
            Issue.record("Expected .ordersSnapshot at index 4.")
        }

        #expect(received[5] == .quoteUpdated(contractId: nvda.id, quote: postSubscribeQuote))
    }

    @Test("Slow reader pausing across 10,000 quotes keeps bounded memory, receives every execution in order, and sees at most one waiting quote/book/greeks per Contract.id")
    func slowReaderAcrossTenThousandQuotesPreservesEveryExecutionAndCoalescesPerContract() async throws {
        let tslaStock = try Contract.stock("TSLA", conId: 76_792_991, name: "Tesla Inc")
        let tslaPut = try Contract.option(
            underlying: "TSLA",
            expiry: "20261218",
            strike: 340.0,
            right: .put,
            conId: 767_929_910
        )
        let nvdaStock = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp")
        #expect(tslaStock.id != tslaPut.id)
        #expect(tslaStock.symbol == tslaPut.symbol)

        let hub = BrokerEventHub(
            initialState: BrokerStateSnapshot(
                connection: .connected(accountId: "DU0000000", mode: .paper, serverVersion: 228, readOnly: false, farms: [])
            )
        )
        let tracked = hub.subscribeTracked()
        let streamId = tracked.id
        let stream = tracked.stream

        // Do NOT read from `stream` while publishing 10,000 quotes, 600 depth updates, 600 greek updates, and 25 executions.
        let contracts = [tslaStock, tslaPut, nvdaStock]
        var expectedExecIds: [String] = []
        var latestQuoteByContractId: [String: Quote] = [:]
        var latestBookByContractId: [String: OrderBookSnapshot] = [:]
        var latestGreekDeltaByContractId: [String: Double] = [:]

        for i in 1...10_000 {
            let contract = contracts[(i - 1) % contracts.count]
            let px = 100.0 + Double(i) * 0.01
            let q = Quote(symbol: contract.symbol, last: px, bid: px - 0.01, ask: px + 0.01)
            latestQuoteByContractId[contract.id] = q
            hub.publish(.quoteUpdated(contractId: contract.id, quote: q))

            if i.isMultiple(of: 16) {
                let book = OrderBookSnapshot(
                    symbol: contract.symbol,
                    bids: [DepthLevel(price: px - 0.01, size: 100, marketMaker: "NSDQ")],
                    asks: [DepthLevel(price: px + 0.01, size: 100, marketMaker: "ARCA")],
                    isFullDepthSubscribed: true
                )
                latestBookByContractId[contract.id] = book
                hub.publish(.depthUpdated(contractId: contract.id, book: book))
            }

            if i.isMultiple(of: 16) && contract.kind == .option {
                let delta = -0.10 - Double(i % 50) * 0.01
                latestGreekDeltaByContractId[contract.id] = delta
                hub.publish(
                    .optionGreeksUpdated(
                        contract: contract,
                        greeks: OptionGreeks(impliedVolatility: 0.45, delta: delta, optionPrice: px)
                    )
                )
            }

            if i.isMultiple(of: 400) {
                let execIndex = i / 400
                let execId = "exec-\(execIndex)"
                expectedExecIds.append(execId)
                let exec = try OrderExecution(
                    id: execId,
                    execId: execId,
                    orderId: 5_000 + execIndex,
                    accountId: "DU0000000",
                    contract: contract,
                    side: .buy,
                    quantity: 10,
                    price: px,
                    venue: "SMART",
                    timestamp: TestClock.canonicalNow.addingTimeInterval(Double(execIndex))
                )
                hub.publish(.executionRecorded(exec))
            }
        }

        #expect(expectedExecIds.count == 25)
        // Backing buffer compacted tombstones periodically, keeping slot count strictly bounded (< 600 vs > 11,000 published).
        #expect(hub.allocatedSlotCount(for: streamId) < 600)

        hub.finishAll()

        var drained: [BrokerEvent] = []
        for await event in stream {
            drained.append(event)
        }

        let receivedExecIds = drained.compactMap { event -> String? in
            if case .executionRecorded(let exec) = event { return exec.execId }
            return nil
        }
        #expect(receivedExecIds == expectedExecIds)

        var quoteCountsByContract: [String: Int] = [:]
        var receivedQuotesByContract: [String: Quote] = [:]
        var bookCountsByContract: [String: Int] = [:]
        var receivedBooksByContract: [String: OrderBookSnapshot] = [:]
        var greekCountsByContract: [String: Int] = [:]
        var receivedGreekDeltasByContract: [String: Double] = [:]

        for event in drained {
            switch event {
            case .quoteUpdated(let contractId, let quote):
                quoteCountsByContract[contractId, default: 0] += 1
                receivedQuotesByContract[contractId] = quote
            case .depthUpdated(let contractId, let book):
                bookCountsByContract[contractId, default: 0] += 1
                receivedBooksByContract[contractId] = book
            case .optionGreeksUpdated(let contract, let greeks):
                greekCountsByContract[contract.id, default: 0] += 1
                receivedGreekDeltasByContract[contract.id] = greeks.delta
            default:
                break
            }
        }

        for c in contracts {
            #expect(quoteCountsByContract[c.id] == 1)
            #expect(receivedQuotesByContract[c.id] == latestQuoteByContractId[c.id])
            #expect(bookCountsByContract[c.id] == 1)
            #expect(receivedBooksByContract[c.id] == latestBookByContractId[c.id])
        }
        #expect(greekCountsByContract[tslaPut.id] == 1)
        #expect(receivedGreekDeltasByContract[tslaPut.id] == latestGreekDeltaByContractId[tslaPut.id])
    }

    private static func prices(of events: [BrokerEvent], contractId: String) -> [Double] {
        events.compactMap { event in
            guard case .quoteUpdated(contractId, let quote) = event else { return nil }
            return quote.last
        }
    }

    @Test("The reader that watches alerts gets the prices and deltas at which the course turned while it did not read, any other the newest")
    func alertReaderGetsTheTurns() async throws {
        let nvda = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp")
        let call = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185, right: .call)
        let hub = BrokerEventHub()
        let feed = hub.feed()
        let plain = hub.subscribe()
        for (price, delta) in zip([100.0, 101, 103, 103, 102, 99, 100], [0.50, 0.52, 0.55, 0.55, 0.53, 0.41, 0.40]) {
            hub.publish([
                .quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: price)),
                // The last price of an option is an old one: alerts are measured on the middle.
                .quoteUpdated(contractId: call.id, quote: Quote(symbol: "NVDA", last: price / 10, bid: 4.9, ask: 5.1)),
                .optionGreeksUpdated(contract: call, greeks: OptionGreeks(delta: delta))
            ])
        }
        hub.finishAll()

        var read: [BrokerEvent] = [], merged: [BrokerEvent] = []
        for await event in feed.events { read.append(event) }
        for await event in plain { merged.append(event) }
        #expect(Self.prices(of: read, contractId: nvda.id) == [100, 103, 99, 100])
        #expect(Self.prices(of: read, contractId: call.id) == [10])
        #expect(read.compactMap { event -> Double? in
            guard case .optionGreeksUpdated(_, let greeks) = event else { return nil }
            return greeks.delta
        } == [0.50, 0.55, 0.40])
        #expect(Self.prices(of: merged, contractId: nvda.id) == [100])
    }

    @Test("However long the reader that watches alerts is away, a few turns wait for it, with the highest and the lowest price")
    func waitingTurnsAreFew() async throws {
        let nvda = try Contract.stock("NVDA", conId: 4_815_747, name: "NVIDIA Corp")
        var state: UInt64 = 1
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 33) / Double(UInt32.max >> 1)
        }
        for round in 0..<100 {
            let hub = BrokerEventHub()
            let feed = hub.feed()
            var sent = [150.0]
            for _ in 0..<1_000 {
                // Every other round jumps about, the others walk.
                sent.append(round.isMultiple(of: 2) ? 100 + 100 * random() : max(1, sent[sent.count - 1] + random() - 0.5))
                hub.publish(.quoteUpdated(contractId: nvda.id, quote: Quote(symbol: "NVDA", last: sent.last)))
            }
            sent.removeFirst()
            hub.finishAll()

            var read: [BrokerEvent] = []
            for await event in feed.events { read.append(event) }
            let prices = Self.prices(of: read, contractId: nvda.id)
            #expect(prices.count <= 17)
            #expect(prices.max() == sent.max())
            #expect(prices.min() == sent.min())
            #expect(prices.last == sent.last)
        }
    }

    @Test("A feed is read when its reader has worked off the last event, not when it has taken it")
    func feedKnowsWhenItIsRead() async throws {
        let hub = BrokerEventHub()
        let feed = hub.feed()
        #expect(!feed.isRead(), "the state at the start waits")
        let (worked, work) = AsyncStream.makeStream(of: Void.self)
        let (taken, take) = AsyncStream.makeStream(of: Void.self)
        let reader = Task {
            var steps = worked.makeAsyncIterator()
            for await _ in feed.events {
                take.yield()
                await steps.next()
            }
        }
        var arrivals = taken.makeAsyncIterator()
        await arrivals.next()
        #expect(!feed.isRead(), "the reader is still busy with it")
        work.yield()
        while !feed.isRead() { await Task.yield() }
        reader.cancel()
        await reader.value
        hub.publish(.dataBudgetUpdated(BrokerDataBudget()))
        #expect(feed.isRead(), "nobody reads any longer")
    }

    @Test("Looking 200,000 times whether everything was read costs nothing, and the reader can go while somebody looks", .timeLimit(.minutes(1)))
    func lookingCostsNothing() async throws {
        let hub = BrokerEventHub()
        var feed: BrokerEventFeed? = hub.feed()
        let events = try #require(feed).events
        let asked = AsyncStream<Void>.makeStream()
        let goOn = AsyncStream<Void>.makeStream()
        hub.publish(.accountUpdated(try Self.makeSampleAccount()))
        #expect(feed?.isRead() == false)
        let reading = Task {
            for await event in events {
                guard case .accountUpdated = event else { continue }
                asked.continuation.yield()
                for await _ in goOn.stream { break }
            }
        }
        for await _ in asked.stream { break }
        // Taken, but not dealt with.
        #expect(feed?.isRead() == false)
        goOn.continuation.yield()
        while feed?.isRead() == false { try await Task.sleep(for: .milliseconds(1)) }
        for _ in 0..<200_000 where feed?.isRead() != true { Issue.record("nothing was published"); break }
        reading.cancel()
        await reading.value
        #expect(feed?.isRead() == true)
        feed = nil
    }

    @Test("Subscriber queues unregister automatically on early loop break and on Task cancellation")
    func subscriberUnregistersOnBreakAndOnCancellation() async {
        let hub = BrokerEventHub()
        #expect(hub.activeSubscriberCount == 0)

        do {
            let stream = hub.subscribe()
            #expect(hub.activeSubscriberCount == 1)
            for await _ in stream {
                break
            }
        }
        #expect(hub.activeSubscriberCount == 0)

        let readerTask = Task {
            let stream = hub.subscribe()
            var count = 0
            for await _ in stream {
                count += 1
            }
            return count
        }
        while hub.activeSubscriberCount == 0 {
            await Task.yield()
        }
        #expect(hub.activeSubscriberCount == 1)
        readerTask.cancel()
        let readCount = await readerTask.value
        #expect(readCount <= 1)
        #expect(hub.activeSubscriberCount == 0)
    }

    @Test("Every ready-made English text in broker and account models carries its raw date, trade date, minute, number, or enum")
    func everyReadyMadeTextCarriesItsRawValue() throws {
        // 1. GatewayInfoSnapshot: nightlyRestartMinuteET + permission enums + serverVersion
        let gwDefault = GatewayInfoSnapshot()
        #expect(gwDefault.serverVersion == 228)
        #expect(gwDefault.gatewayVersionLabel == "IB Gateway 10.53")
        #expect(gwDefault.nightlyRestartMinuteET == 1_425)
        #expect(gwDefault.nightlyRestartLabel == "11:45 PM ET")
        #expect(gwDefault.usEquitiesPermission == .streaming)
        #expect(gwDefault.usEquitiesPermissionLabel == "Streaming")
        #expect(gwDefault.usOptionsPermission == .streaming)
        #expect(gwDefault.usOptionsPermissionLabel == "Streaming")

        let gwNoRestart = GatewayInfoSnapshot(
            nightlyRestartLabel: nil,
            usEquitiesPermission: .delayed,
            usOptionsPermission: .unsubscribed
        )
        #expect(gwNoRestart.nightlyRestartMinuteET == nil)
        #expect(gwNoRestart.nightlyRestartLabel == nil)
        #expect(gwNoRestart.usEquitiesPermission == .delayed)
        #expect(gwNoRestart.usEquitiesPermissionLabel == "Delayed 15\u{2013}20 min")
        #expect(gwNoRestart.usOptionsPermission == .unsubscribed)
        #expect(gwNoRestart.usOptionsPermissionLabel == "Not subscribed")

        // 2. AccountFigures, MarginLookAhead, PostExpirationOutlook, and AccountProjection tag normalization
        let normalized = try AccountProjection.normalizeIBAccountTags(
            accountId: "DU0000000",
            tags: [
                RawIBAccountTagValue(key: "NetLiquidation", value: "248840.30", currency: "USD"),
                RawIBAccountTagValue(key: "ExcessLiquidity", value: "122059.00", currency: "USD"),
                RawIBAccountTagValue(key: "AccountUpdateTime", value: "13:50", currency: ""),
                RawIBAccountTagValue(key: "LookAheadNextChange", value: "16:00", currency: ""),
                RawIBAccountTagValue(key: "LookAheadInitMarginReq", value: "168410.00", currency: "USD"),
                RawIBAccountTagValue(key: "PostExpirationMargin", value: "117180.00", currency: "USD"),
                RawIBAccountTagValue(key: "PostExpirationExcess", value: "131660.30", currency: "USD")
            ],
            postExpirationLabel: "Dec 18",
            postExpirationDate: TradeDate(year: 2026, month: 12, day: 18)
        ).figures
        #expect(normalized.asOfLabel == "1:50 PM")
        #expect(normalized.asOfMinuteET == 830)
        #expect(normalized.lookAhead?.atLabel == "4:00 PM")
        #expect(normalized.lookAhead?.atMinute == 960)
        #expect(normalized.lookAhead?.atMinuteET == 960)
        #expect(normalized.postExpiration?.expiryLabel == "Dec 18")
        #expect(normalized.postExpiration?.expiryDate == TradeDate(year: 2026, month: 12, day: 18))

        // 3. OptionExpirationSpec, OptionExpirySummary, OptionChainSnapshot, OptionModelQuote
        let dec24 = TradeDate(year: 2026, month: 12, day: 24)
        let halfDaySpec = OptionExpirationSpec(
            tradeDate: dec24,
            dte: 20,
            kind: .weekly,
            expectedMove: 12.40,
            expectedMovePercent: 6.72,
            lastTradeMinuteET: 780
        )
        #expect(halfDaySpec.tradeDate == dec24)
        #expect(halfDaySpec.label == "Dec 24")
        #expect(halfDaySpec.longLabel == "Dec 24 2026")
        #expect(halfDaySpec.lastTradeMinuteET == 780)
        #expect(halfDaySpec.lastTradeTimeLabel == "Last trade 1:00 PM ET")
        #expect(halfDaySpec.summary.lastTradeMinuteET == 780)

        let nvda = try Contract.stock(
            "NVDA",
            dividend: DividendInfo(trailingTwelveMonths: 0.04, nextTwelveMonths: 0.04, nextExDate: "Mar 10 2027", nextAmount: 0.01),
            earnings: EarningsEstimate(dateLabel: "Feb 24 2027", shortLabel: "Feb 24", daysToEarnings: 82, timing: .afterClose)
        )
        #expect(nvda.dividend?.nextExTradeDate == TradeDate(year: 2027, month: 3, day: 10))
        #expect(nvda.earnings?.tradeDate == TradeDate(year: 2027, month: 2, day: 24))

        let chain = try #require(
            OptionChain.buildModelChain(
                for: nvda,
                expiryDate: TradeDate(year: 2026, month: 12, day: 18),
                spot: 184.35,
                impliedVolatility: 0.48
            )
        )
        let chainSnap = OptionChainSnapshot(chain: chain, asOfTimestamp: TestClock.canonicalNow)
        #expect(chainSnap.expiryDate == TradeDate(year: 2026, month: 12, day: 18))
        #expect(chainSnap.expiryLabel == "Dec 18")

        let optContract = try Contract.option(underlying: "NVDA", expiry: "20261218", strike: 185.0, right: .call)
        let modelQuote = OptionModelQuote(
            contract: optContract,
            spot: 184.35,
            optionPrice: 6.80,
            impliedVolatility: 0.48,
            greeks: OptionGreeks(impliedVolatility: 0.48, delta: 0.50)
        )
        #expect(modelQuote.source == .ibModel)
        #expect(modelQuote.sourceLabel == "IB model")

        // 4. NewsHeadline, NewsArticleBody, ScannerDescriptor, ScannerRow, and OrderBookSnapshot
        let headline = NewsHeadline(
            id: "h1",
            providerCode: "BRFG",
            providerName: "Briefing.com",
            timestamp: TestClock.canonicalNow,
            dayOffset: 0,
            minuteET: 832,
            timeLabel: "1:52 PM",
            headline: "Midday rally"
        )
        #expect(headline.tradeDate == .canonicalMockToday)
        #expect(headline.minuteET == 832)

        let article = NewsArticleBody(
            id: "h1",
            providerCode: "BRFG",
            providerName: "Briefing.com",
            timestamp: TestClock.canonicalNow,
            dayOffset: 0,
            minuteET: 832,
            timeLabel: "1:52 PM",
            headline: "Midday rally",
            paragraphs: ["Stocks advanced."]
        )
        #expect(article.tradeDate == .canonicalMockToday)
        #expect(article.minuteET == 832)

        let descriptor = ScannerDescriptor(code: "MOST_ACTIVE")
        #expect(descriptor.preset == .mostActive)
        #expect(descriptor.displayName == "Most active")

        let scannerRow = ScannerRow(
            scannerCode: "MOST_ACTIVE",
            rank: 1,
            contract: nvda,
            last: 184.35,
            changePercent: 3.34,
            volume: 100_000_000,
            extraKind: .dollarVolume,
            extraValue: 18_435_000_000.0,
            extraLabel: "$18.4B",
            metricValue: 100_000_000.0
        )
        #expect(scannerRow.preset == .mostActive)
        #expect(scannerRow.extraKind == .dollarVolume)
        #expect(scannerRow.extraValue == 18_435_000_000.0)

        let nyseBook = OrderBookSnapshot(
            symbol: "TSM",
            bids: [],
            asks: [],
            isFullDepthSubscribed: false,
            note: "Top of book only. A full book needs NYSE OpenBook at IB."
        )
        #expect(nyseBook.limitation == .nyseTopOfBookOnly)
    }
}

@Suite("What a real Gateway adds to its details")
struct GatewayControlTests {
    @Test("An older text without the new fields is read with their defaults")
    func readsAnOlderText() throws {
        let old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(GatewayInfoSnapshot(isReadOnlyAPI: true))) as? [String: Any]
        var fields = try #require(old)
        for name in ["readOnlyReasons", "problem", "showsOrders"] { fields[name] = nil }
        let read = try JSONDecoder().decode(GatewayInfoSnapshot.self, from: JSONSerialization.data(withJSONObject: fields))
        #expect(read.readOnlyReasons.isEmpty && read.problem == nil && read.showsOrders && read.isReadOnlyAPI)
    }

    @Test("The new fields come back from a text, and a new budget leaves them as they are")
    func newFieldsStay() throws {
        let info = GatewayInfoSnapshot(
            accountId: nil, unreadMessages: 3, readOnlyReasons: [.keel, .gateway], problem: .notPaper, showsOrders: false
        )
        #expect(try JSONDecoder().decode(GatewayInfoSnapshot.self, from: JSONEncoder().encode(info)) == info)
        var snapshot = BrokerStateSnapshot()
        snapshot.apply(.gatewayInfoUpdated(info))
        snapshot.apply(.dataBudgetUpdated(BrokerDataBudget(marketDataLinesUsed: 9)))
        let after = try #require(snapshot.gatewayInfo)
        #expect(after.budget.marketDataLinesUsed == 9 && after.unreadMessages == 3 && !after.showsOrders)
        #expect(after.readOnlyReasons == [.keel, .gateway] && after.problem == .notPaper)
    }

    @Test("A place never comes into a text")
    func aPlaceIsSilent() {
        let place = GatewayPlace(host: "192.0.2.7", port: 9, clientId: 41)
        var dumped = ""
        dump(place, to: &dumped)
        for text in ["\(place)", String(reflecting: place), dumped, "\([place])", "\(Optional(place) as Any)"] {
            #expect(!text.contains("192.0.2.7"))
        }
    }

    @Test("Six problems are worth another attempt, four are not")
    func finalProblems() {
        #expect(GatewayProblem.allCases.filter(\.isFinal) == [.clientNumberInUse, .notPaper, .tooOld, .notInDollars])
    }
}
