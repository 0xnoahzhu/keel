import Foundation
import KeelDomain
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// `PLAN.md` `A82`: the queue in front of the socket, with a clock that only the test moves.
@Suite("A82: the queue keeps IB's limits", .timeLimit(.minutes(1)))
struct KeepingTheLimitsTests {
    /// What has got its turn, in the order it came.
    private actor Turns {
        private(set) var names: [String] = []
        func add(_ name: String) { names.append(name) }
    }

    private static func bars(_ number: Int32, size: String = "5 mins", show: String = "TRADES") -> IBRequest {
        .reqHistoricalData(IBHistoricalDataRequest(
            reqId: number, contract: IBWireContract(conId: 10_000 + number, symbol: "S\(number)", secType: "STK", exchange: "SMART", currency: "USD"),
            barSizeSetting: size, duration: "1 D", whatToShow: show
        ))
    }

    private static func waits(_ condition: () async -> Bool) async {
        while await !condition(), !Task.isCancelled { await Task.yield() }
    }

    @Test("A message counts from the moment it was handed to the socket, and half a second longer than IB says")
    func countsFromTheSocket() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(clock: clock)
        var turns: [IBPacingTurn] = []
        for _ in 0..<45 { turns.append(try await pacing.turn(for: .reqPositions)) }
        let next = Task { try await pacing.turn(for: .reqPositions) }
        await Self.waits { await pacing.queuedGeneralMessageCount == 1 }

        // They had their turn long ago and are still on their way.
        clock.advance(seconds: 5)
        #expect(await pacing.queuedGeneralMessageCount == 1)
        for turn in turns { await pacing.left(turn) }
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(seconds: 1.45)
        #expect(await pacing.queuedGeneralMessageCount == 1)
        clock.advance(seconds: 0.05)
        await pacing.left(try await next.value)
    }

    @Test("What does not leave after all gives its place back at once")
    func givesBack() async throws {
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1), clock: TestClock())
        let first = try await pacing.turn(for: Self.bars(1))
        let second = Task { try await pacing.turn(for: Self.bars(2)) }
        await Self.waits { await pacing.queuedGeneralMessageCount == 1 }
        await pacing.didNotLeave(first)
        _ = try await second.value
        #expect(await pacing.metrics().largerHistoryLast10Min == 1)
    }

    @Test("Toward the 60 count bars of 30 seconds or less, ticks of the past and the earliest date; nothing else")
    func twoKinds() throws {
        func isSmall(_ request: IBRequest) -> Bool? { IBHistoricalPacingDescriptor(request: request)?.isSmall }
        for size in ["1 secs", "5 secs", "30 secs"] { #expect(isSmall(Self.bars(1, size: size)) == true) }
        for size in ["1 min", "5 mins", "1 hour", "1 day", "1 week", "1 month"] { #expect(isSmall(Self.bars(1, size: size)) == false) }
        #expect(isSmall(Self.bars(1, size: "1 day", show: "SCHEDULE")) == false)
        let contract = IBWireContract(symbol: "AAPL")
        #expect(isSmall(.reqHistoricalTicks(IBHistoricalTicksRequest(
            reqId: 1, contract: contract, startDateTime: "20261222 09:30:00 US/Eastern", numberOfTicks: 10, whatToShow: "TRADES", useRTH: true
        ))) == true)
        #expect(isSmall(.reqHeadTimestamp(IBHeadTimestampRequest(reqId: 1, contract: contract, useRTH: true, whatToShow: "TRADES"))) == true)
    }

    @Test("A full hour of small bars holds no larger one up, and of the larger ones eight are open at the same time")
    func larger() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: clock)
        for number in 1...60 { try await pacing.acquire(for: Self.bars(Int32(number), size: "5 secs")) }
        #expect(await pacing.historyWeightUsedInWindow() == 60)
        for number in 101...108 { try await pacing.acquire(for: Self.bars(Int32(number))) }
        #expect(await pacing.historyWeightUsedInWindow() == 60)

        let ninth = Task { try await pacing.acquire(for: Self.bars(109)) }
        await Self.waits { await pacing.queuedHistoricalRequestCount == 1 }
        await pacing.historyEnded(103, isAnswered: true)
        try await ninth.value
        #expect(await pacing.metrics().openLargerHistory == 8)

        // Nobody ever hears of the other answers: after a minute they no longer hold the others up.
        let tenth = Task { try await pacing.acquire(for: Self.bars(110)) }
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(seconds: 60)
        try await tenth.value
    }

    @Test("REH-T16: volume by price does not count with the candles, and leaves when their ten minutes are used up")
    func volumeByPriceApart() async throws {
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: TestClock())
        func ask(_ request: IBRequest, _ number: Int32) async throws {
            try await BrokerAsker.$attention.withValue(BrokerAttention(.inFront)) { try await pacing.acquire(for: request) }
            await pacing.historyEnded(number, isAnswered: true)
        }
        func volume(_ number: Int32) -> IBRequest {
            .reqHistogramData(IBHistogramDataRequest(
                reqId: number, contract: IBWireContract(conId: 10_000 + number, symbol: "S", secType: "STK", exchange: "SMART", currency: "USD"),
                useRTH: true, timePeriod: "5 days"
            ))
        }
        for number in Int32(1)...30 { try await ask(volume(number), number) }
        // The clock stands still: these return at once, or never.
        for number in Int32(101)...340 { try await ask(Self.bars(number), number) }
        let candles = Task { try await ask(Self.bars(341), 341) }
        await Self.waits { await pacing.queuedHistoricalRequestCount == 1 }
        for number in Int32(401)...410 { try await ask(volume(number), number) }
        #expect(await pacing.queuedHistoricalRequestCount == 1)
        candles.cancel()
    }

    @Test("What is out of sight takes three of the eight places, and a chart that comes then leaves at once")
    func placesForSight() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: clock)
        let hidden = (Int32(1)...7).map { number in
            Task { try await BrokerAsker.$attention.withValue(BrokerAttention(.outOfSight)) { try await pacing.acquire(for: Self.bars(number)) } }
        }
        while await pacing.queuedHistoricalRequestCount < 4 { await Task.yield() }
        #expect(await pacing.metrics().openLargerHistory == 3)
        // The clock stands still: this returns at once, or never.
        try await BrokerAsker.$attention.withValue(BrokerAttention(.inFront)) { try await pacing.acquire(for: Self.bars(8)) }
        #expect(await pacing.queuedHistoricalRequestCount == 4)
        hidden.forEach { $0.cancel() }
    }

    @Test("What is out of sight leaves a third of the ten minutes to what is looked at, for both kinds of history")
    func tenMinutesForSight() async throws {
        for (size, all) in [("5 mins", 240), ("30 secs", 60)] {
            let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: TestClock())
            func ask(_ number: Int, _ rank: BrokerAttention.Rank) async throws {
                try await BrokerAsker.$attention.withValue(BrokerAttention(rank)) { try await pacing.acquire(for: Self.bars(Int32(number), size: size)) }
                await pacing.historyEnded(Int32(number), isAnswered: true)
            }
            for number in 1...(all / 3 * 2) { try await ask(number, .outOfSight) }
            let hidden = Task { try await ask(1_000, .outOfSight) }
            await Self.waits { await pacing.queuedHistoricalRequestCount == 1 }
            // The clock stands still: these return at once, or never.
            let forAll = size == "5 mins" ? 200 : all
            for number in (all / 3 * 2 + 1)...forAll { try await ask(number, number.isMultiple(of: 2) ? .inFront : .inSight) }
            #expect(await pacing.queuedHistoricalRequestCount == 1)
            guard forAll < all else {
                hidden.cancel()
                continue
            }
            // The last sixth of the larger ones is for what is in front alone (`A100`), and who waits for it knows how long.
            let page = BrokerAttention(.inSight)
            let tile = Task { try await BrokerAsker.$attention.withValue(page) { try await pacing.acquire(for: Self.bars(2_000, size: size)) } }
            await Self.waits { await pacing.queuedHistoricalRequestCount == 2 }
            for number in (forAll + 1)...all { try await ask(number, .inFront) }
            #expect(await pacing.queuedHistoricalRequestCount == 2)
            let wait = try #require(page.waitsUntil).timeIntervalSince(TestClock().now)
            #expect(wait > 590 && wait < 610, "ten minutes after the first question: \(wait)")
            tile.cancel()
            await Self.waits { page.waitsUntil == nil }
            hidden.cancel()
        }
    }

    @Test("A new connection frees the eight places, but the same question still waits its 15 seconds")
    func sameQuestionAfterTheReturn() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: clock)
        for number in Int32(1)...8 { try await pacing.acquire(for: Self.bars(number)) }
        clock.advance(seconds: 4)
        await pacing.resetMessageRate()
        await pacing.forgetOpenHistory()
        #expect(await pacing.metrics().openLargerHistory == 0)
        try await pacing.acquire(for: Self.bars(9))
        let again = Task { try await pacing.acquire(for: Self.bars(1)) }
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(seconds: 11.45)
        #expect(await pacing.queuedHistoricalRequestCount == 1)
        clock.advance(seconds: 0.05)
        try await again.value
    }

    @Test("240 larger questions in ten minutes, and the next one waits for the first of them to be ten minutes old")
    func ceiling() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: clock)
        // What is in front may use all of them (`A100`).
        func ask(_ number: Int32) async throws {
            try await BrokerAsker.$attention.withValue(BrokerAttention(.inFront)) { try await pacing.acquire(for: Self.bars(number)) }
        }
        for number in Int32(1)...240 {
            try await ask(number)
            await pacing.historyEnded(number, isAnswered: true)
        }
        let metrics = await pacing.metrics()
        #expect(metrics.largerHistoryLast10Min == 240 && metrics.largerHistoryAnsweredLast10Min == 240 && metrics.historyWeightLast10Min == 0)
        let next = Task { try await ask(241) }
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(seconds: 600)
        #expect(await pacing.queuedHistoricalRequestCount == 1)
        clock.advance(seconds: 0.5)
        try await next.value
    }

    @Test("After a 162 about a larger bar every question counts toward the 60, until the session ends; after one about a small bar not")
    func fallback() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: clock)
        try await pacing.acquire(for: Self.bars(1, size: "5 secs"))
        #expect(await pacing.noteHistoricalPacingViolation(request: 1) == false)
        clock.advance(seconds: 15)
        for number in Int32(2)...60 {
            try await pacing.acquire(for: Self.bars(number))
            await pacing.historyEnded(number, isAnswered: true)
        }
        #expect(await pacing.historyWeightUsedInWindow() == 1)
        #expect(await pacing.noteHistoricalPacingViolation(request: 60))
        #expect(await pacing.historyWeightUsedInWindow() == 60)
        #expect(await pacing.noteHistoricalPacingViolation(request: 60) == false, "It is said once.")

        let next = Task { try await pacing.acquire(for: Self.bars(61)) }
        await clock.waitForSleepers(atLeast: 1)
        clock.advance(seconds: 60)
        #expect(await pacing.queuedHistoricalRequestCount == 1, "The pause of fifteen seconds is over, the ten minutes are not.")
        next.cancel()
        await pacing.resetMessageRate()
        try await pacing.acquire(for: Self.bars(62))
    }

    @Test("A refusal of the same question asked a moment ago says nothing about the ten minutes")
    func refusedAsRepeated() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: clock)
        // The number of a question is new each time, what it asks for is not.
        func ask(_ number: Int32) async throws {
            guard case .reqHistoricalData(var question) = Self.bars(1) else { return }
            question.reqId = number
            try await pacing.acquire(for: .reqHistoricalData(question))
        }
        try await ask(1)
        clock.advance(seconds: 15.5)
        try await ask(2)
        #expect(await pacing.noteHistoricalPacingViolation(request: 2) == false)
        #expect(await pacing.countsEveryHistory == false)
        clock.advance(seconds: 60)
        try await ask(3)
        #expect(await pacing.noteHistoricalPacingViolation(request: 3), "A minute later only the ten minutes are left to explain it.")
    }

    @Test("Orders first, then what is in front of the person, the page in sight, and the rest; a question can move forward while it waits")
    func order() async throws {
        let clock = TestClock()
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1), clock: clock)
        try await pacing.acquire(for: .reqPositions)
        let turns = Turns()
        let moved = BrokerAttention(.outOfSight)
        let questions: [(String, BrokerAttention?)] = [
            ("list", BrokerAttention(.outOfSight)), ("page", nil), ("moved", moved), ("chart", BrokerAttention(.inFront)), ("page 2", BrokerAttention(.inSight))
        ]
        var waiting = 0
        for (number, question) in questions.enumerated() {
            _ = Task {
                try await BrokerAsker.$attention.withValue(question.1) { try await pacing.acquire(for: Self.bars(Int32(number))) }
                await turns.add(question.0)
            }
            waiting += 1
            await Self.waits { await pacing.queuedGeneralMessageCount == waiting }
        }
        _ = Task {
            try await pacing.acquire(for: .cancelOrder(IBCancelOrderRequest(orderId: 7)))
            await turns.add("order")
        }
        await Self.waits { await pacing.queuedGeneralMessageCount == 6 }
        moved.rank = .inFront
        for count in 1...6 {
            await clock.waitForSleepers(atLeast: 1)
            clock.advance(seconds: 1.5)
            await Self.waits { await turns.names.count == count }
        }
        #expect(await turns.names == ["order", "moved", "chart", "page", "page 2", "list"])
    }

    @Test("What waits for a place among the eight goes by the same order, and what is taken back never leaves")
    func historyOrder() async throws {
        let pacing = PacingScheduler(configuration: IBPacingConfiguration(initialMaxMessagesPerSecond: 1_000), clock: TestClock())
        for number in Int32(1)...8 { try await pacing.acquire(for: Self.bars(number)) }
        let turns = Turns()
        func ask(_ name: String, _ number: Int32, _ rank: BrokerAttention.Rank) -> Task<Void, any Error> {
            Task {
                try await BrokerAsker.$attention.withValue(BrokerAttention(rank)) { try await pacing.acquire(for: Self.bars(number)) }
                await turns.add(name)
            }
        }
        let list = ask("list", 20, .outOfSight)
        await Self.waits { await pacing.queuedHistoricalRequestCount == 1 }
        let left = ask("the symbol before", 21, .inFront)
        await Self.waits { await pacing.queuedHistoricalRequestCount == 2 }
        let chart = ask("chart", 22, .inFront)
        await Self.waits { await pacing.queuedHistoricalRequestCount == 3 }
        left.cancel()
        await #expect(throws: CancellationError.self) { try await left.value }
        await pacing.historyEnded(1, isAnswered: true)
        try await chart.value
        // Five of the eight places are not for a list: it leaves when only two are taken.
        for number in Int32(2)...6 { await pacing.historyEnded(number, isAnswered: true) }
        #expect(await pacing.queuedHistoricalRequestCount == 1)
        await pacing.historyEnded(7, isAnswered: true)
        try await list.value
        #expect(await turns.names == ["chart", "list"])
    }
}

/// The client in front of a gateway that refuses.
@Suite("A82: the client in front of IB's limits", .timeLimit(.minutes(1)))
struct AskedAgainTests {
    private static func contract(_ symbol: String) -> IBWireContract {
        IBWireContract(symbol: symbol, secType: "STK", exchange: "SMART", currency: "USD")
    }

    private static func waits(_ condition: () async -> Bool) async {
        while await !condition(), !Task.isCancelled { await Task.yield() }
    }

    private func rig(messages: Int) async throws -> MockGatewayRig {
        let rig = await MockGatewayRig(limits: .none)
        try await rig.client.connect()
        // What the start has sent is more than two seconds old.
        rig.clock.advance(seconds: 3)
        var limits = MockGateway.Limits.none
        limits.messagesPerSecond = messages
        await rig.gateway.setLimits(limits)
        return rig
    }

    @Test("After a 100 what has no answer is asked again, once, and everybody gets one")
    func again() async throws {
        let rig = try await rig(messages: 3)
        let symbols = ["AAPL", "NVDA", "SPY", "QQQ", "AMD", "TSLA"]
        let answers = symbols.map { symbol in Task { try await rig.client.fetchContractDetails(Self.contract(symbol)) } }
        await rig.gateway.waitForRequest("ContractDataRequest", count: 6)
        await Self.waits { await rig.client.limits.again != nil }
        await rig.gateway.setLimits(.none)
        // The heartbeat, and the patience before the second question.
        try await rig.sleepers(2)
        rig.clock.advance(seconds: IBLimitsBook.patienceSeconds)
        for answer in answers { #expect(try await answer.value.isEmpty == false) }
        #expect(await rig.gateway.requests(named: "ContractDataRequest").count == 9, "Three were refused, and only they are asked again.")
        await rig.end()
    }

    @Test("A quote that was refused gets a new line and its prices")
    func quote() async throws {
        let rig = try await rig(messages: 0)
        let target = IBSubscriptionTarget(wireContract: Self.contract("AAPL"))
        try await rig.client.subscribeMarketData(target: target, role: .foreground)
        await Self.waits { await rig.client.limits.again != nil }
        await rig.gateway.setLimits(.none)
        try await rig.sleepers(2)
        rig.clock.advance(seconds: IBLimitsBook.patienceSeconds)
        await rig.gateway.waitForRequest("MarketDataRequest", count: 2)
        await Self.waits { await rig.client.limits.unanswered.isEmpty }
        await rig.end()
    }

    @Test("An order that was refused is never sent a second time")
    func order() async throws {
        let rig = try await rig(messages: 0)
        let ask = IBPlaceOrderRequest(
            orderId: try await rig.client.allocateOrderId(), contract: Self.contract("AAPL"),
            order: IBWireOrder(action: "BUY", totalQuantity: 1, orderType: "LMT", lmtPrice: 100)
        )
        try await rig.client.send(.placeOrder(ask))
        try await rig.client.send(.cancelOrder(IBCancelOrderRequest(orderId: ask.orderId)))
        await Self.waits { await rig.client.limits.again != nil }
        await rig.gateway.setLimits(.none)
        try await rig.sleepers(2)
        rig.clock.advance(seconds: IBLimitsBook.patienceSeconds)
        await Self.waits { await rig.client.limits.again == nil }
        _ = try await rig.client.fetchContractDetails(Self.contract("AAPL"))
        #expect(await rig.gateway.requests(named: "PlaceOrderRequest").count == 1)
        #expect(await rig.gateway.requests(named: "CancelOrderRequest").count == 1)
        await rig.end()
    }

    @Test("A question that is taken back while it waits never leaves, and nothing is ended that is not open")
    func takenBack() async throws {
        var configuration = MockGatewayRig.wideOpen()
        configuration.pacing.maxLargerHistoryAtOnce = 1
        let rig = await MockGatewayRig(limits: .none, configuration: configuration)
        try await rig.client.connect()
        await rig.gateway.hang()
        let first = Task { try await rig.client.fetchHistoricalSchedule(contract: Self.contract("AAPL")) }
        await rig.gateway.waitForRequest("HistoricalDataRequest")
        let second = Task { try await rig.client.fetchHistoricalSchedule(contract: Self.contract("NVDA")) }
        await Self.waits { await rig.client.pacing.queuedHistoricalRequestCount == 1 }
        second.cancel()
        await #expect(throws: CancellationError.self) { try await second.value }
        await Self.waits { await rig.client.pacing.queuedHistoricalRequestCount == 0 }
        #expect(await rig.gateway.requests(named: "CancelHistoricalData").isEmpty)
        // The one that has left is open: this one is ended.
        first.cancel()
        await #expect(throws: CancellationError.self) { try await first.value }
        await rig.gateway.waitForRequest("CancelHistoricalData")
        #expect(await rig.gateway.requests(named: "HistoricalDataRequest").count == 1)
        await rig.end()
    }
}
