import Foundation
import KeelDomain
import KeelWire
import Testing
@testable import KeelIB
@testable import KeelMock

/// A Gateway whose socket stays open while nothing comes any more (`PLAN.md` A99). The clock is moved by hand, second by second.
@Suite("A99: a Gateway that hangs", .timeLimit(.minutes(1)))
struct HangingGatewayTests {
    private static let nvda = IBSubscriptionTarget(contract: try! Contract.stock("NVDA"))

    private static func watching(_ scenario: WireScenario = WireScenarioBuilder.paperDay()) async throws -> MockGatewayRig {
        var configuration = MockGatewayRig.wideOpen()
        configuration.silenceSeconds = 10
        let rig = await MockGatewayRig(scenario, configuration: configuration)
        _ = try await rig.client.connect()
        return rig
    }

    private static func openLine(_ rig: MockGatewayRig) async throws {
        _ = try await rig.client.subscribeMarketData(target: nvda)
        _ = try await rig.heard()
    }

    /// Lets `seconds` go by. Between two of them everybody who has something to do may do it.
    private static func pass(_ seconds: Int, on rig: MockGatewayRig, each: (Int) async throws -> Void = { _ in }) async throws {
        for second in 1...seconds {
            rig.clock.advance(seconds: 1)
            for _ in 0..<3 { try? await Task.sleep(for: .milliseconds(2)) }
            try await each(second)
        }
    }

    private static func isUp(_ rig: MockGatewayRig) async -> Bool { await rig.client.state.isConnectedToGateway }

    private static func beats(_ rig: MockGatewayRig) async -> Int { await rig.gateway.requests(named: "CurrentTimeRequest").count }

    @Test("8 seconds without a word are no reason to ask, and the connection stands")
    func eightSeconds() async throws {
        let rig = try await Self.watching()
        try await Self.openLine(rig)
        await rig.gateway.hang()
        try await Self.pass(8, on: rig)
        #expect(await Self.beats(rig) == 0)
        await rig.gateway.resume()
        await rig.gateway.trade("NVDA", price: 184)
        try await Self.pass(4, on: rig)
        #expect(await Self.beats(rig) == 0)
        #expect(await Self.isUp(rig))
        await rig.end()
    }

    @Test("Asked after ten seconds, lost after fifteen, and the outage began with the last message", arguments: [40, 200])
    func longHang(seconds: Int) async throws {
        let rig = try await Self.watching()
        try await Self.openLine(rig)
        try await Self.pass(3, on: rig)
        await rig.gateway.trade("NVDA", price: 184)
        _ = try await rig.heard()
        let last = rig.clock.now
        await rig.gateway.hang()
        var askedAt: Int?, lostAt: Int?
        try await Self.pass(seconds, on: rig) { second in
            if askedAt == nil, await Self.beats(rig) > 0 { askedAt = second }
            if lostAt == nil, await !Self.isUp(rig) { lostAt = second }
        }
        let (asked, lost) = (try #require(askedAt), try #require(lostAt))
        #expect((10...11).contains(asked), "\(asked)")
        #expect((15...17).contains(lost), "\(lost)")
        guard case .outageBegan(let began) = try await rig.log.first(where: { if case .outageBegan = $0 { true } else { false } }) else { return }
        #expect(began == last)

        await rig.gateway.resume()
        _ = try await rig.client.reconnect()
        let back = try await rig.log.first { if case .connectivityRestored = $0 { true } else { false } }
        guard case .connectivityRestored(let summary, _) = back else { return }
        #expect(summary.lostAt == last && summary.downDurationSeconds == seconds)
        await rig.end()
    }

    @Test("At night and at a weekend silence is no reason to ask: the heartbeat of thirty seconds stays")
    func quietHours() async throws {
        let day = TradeDate(year: 2026, month: 12, day: 22)
        #expect(!IBLiveness.expectsPrices(at: day.easternDate(hour: 2, minute: 20)))
        #expect(!IBLiveness.expectsPrices(at: day.easternDate(hour: 20, minute: 30)))
        #expect(!IBLiveness.expectsPrices(at: TradeDate(year: 2026, month: 12, day: 26).easternDate(hour: 11, minute: 0)))
        #expect(!IBLiveness.expectsPrices(at: TradeDate(year: 2026, month: 12, day: 25).easternDate(hour: 11, minute: 0)))
        #expect(IBLiveness.expectsPrices(at: day.easternDate(hour: 4, minute: 0)) && IBLiveness.expectsPrices(at: day.easternDate(hour: 19, minute: 59)))

        let rig = try await Self.watching(WireScenarioBuilder.recordedNight())
        try await Self.openLine(rig)
        try await Self.pass(29, on: rig)
        #expect(await Self.beats(rig) == 0)
        try await Self.pass(150, on: rig)
        let beats = await Self.beats(rig)
        #expect((5...6).contains(beats), "\(beats)")
        #expect(await Self.isUp(rig))
        await rig.end()
    }

    @Test("A quiet stretch of the day costs one question in ten seconds at most, and a Gateway that answers it is never lost")
    func quietButThere() async throws {
        let rig = try await Self.watching()
        try await Self.openLine(rig)
        try await Self.pass(120, on: rig)
        // Twelve at most out of turn, and the four of the heartbeat.
        let beats = await Self.beats(rig)
        #expect((4...16).contains(beats), "\(beats)")
        #expect(await Self.isUp(rig))
        await rig.end()
    }

    @Test("A Gateway that is slow to answer and busy with prices is never cut off")
    func slowButBusy() async throws {
        let rig = try await Self.watching()
        try await Self.openLine(rig)
        for _ in 0..<20 { await rig.gateway.interruptNext("CurrentTimeRequest", .silence) }
        try await Self.pass(200, on: rig) { second in
            if second.isMultiple(of: 7) { await rig.gateway.trade("NVDA", price: 184 + Double(second % 3) / 100) }
        }
        #expect(await Self.isUp(rig))
        #expect(await rig.client.missedHeartbeatCount == 0)
        #expect(await Self.beats(rig) >= 6)
        #expect(await !rig.log.all.contains { if case .outageBegan = $0 { true } else { false } })
        await rig.end()
    }

    @Test("A question that ran out of time asks at once, at night too")
    func questionWithoutAnswer() async throws {
        let rig = try await Self.watching(WireScenarioBuilder.recordedNight())
        await rig.gateway.hang()
        let question = Task { try await rig.client.answer(to: .reqMarketRule(IBMarketRuleRequest(marketRuleId: 26)), timeoutSeconds: 12) { _ in .pass } }
        _ = await rig.gateway.waitForRequest("MarketRuleRequest")
        try await Self.pass(11, on: rig)
        #expect(await Self.beats(rig) == 0)
        try await Self.pass(3, on: rig)
        #expect(await Self.beats(rig) == 1)
        try await Self.pass(5, on: rig)
        #expect(await !Self.isUp(rig))
        await #expect(throws: IBClientError.answerTimedOut) { try await question.value }
        await rig.end()
    }

    // MARK: - A silence of this Mac's own doing (`A246`)

    private static func watching(after standstill: Standstill) async throws -> MockGatewayRig {
        var configuration = MockGatewayRig.wideOpen()
        configuration.silenceSeconds = 10
        configuration.standstill = standstill
        let rig = await MockGatewayRig(configuration: configuration)
        _ = try await rig.client.connect()
        try await openLine(rig)
        try await pass(3, on: rig)
        await rig.gateway.trade("NVDA", price: 184)
        _ = try await rig.heard()
        return rig
    }

    private static func outages(_ rig: MockGatewayRig) async -> Int {
        await rig.log.all.count { if case .outageBegan = $0 { true } else { false } }
    }

    @Test("Keel was held up: a silence of 24 seconds costs questions and not the connection")
    func heldUpAndBack() async throws {
        let standstill = Standstill()
        let rig = try await Self.watching(after: standstill)
        standstill.ends(at: rig.clock.uptime)
        await rig.gateway.hang()
        try await Self.pass(24, on: rig)
        #expect(await Self.isUp(rig))
        await rig.gateway.resume()
        await rig.gateway.trade("NVDA", price: 185)
        // As long again, in which it is asked and answers: nothing of the silence is left.
        try await Self.pass(40, on: rig)
        #expect(await Self.isUp(rig))
        #expect(await Self.outages(rig) == 0)
        await rig.end()
    }

    @Test("Held up, and the Gateway is really gone: lost after thirty seconds, and the outage began with the last message", arguments: [true, false])
    func heldUpAndGone(isStillHeldUp: Bool) async throws {
        let standstill = Standstill()
        let rig = try await Self.watching(after: standstill)
        let last = rig.clock.now
        if isStillHeldUp { standstill.begins() } else { standstill.ends(at: rig.clock.uptime) }
        await rig.gateway.hang()
        var lostAt: Int?
        try await Self.pass(40, on: rig) { second in
            if lostAt == nil, await !Self.isUp(rig) { lostAt = second }
        }
        let lost = try #require(lostAt)
        #expect((29...33).contains(lost), "\(lost)")
        guard case .outageBegan(let began) = try await rig.log.first(where: { if case .outageBegan = $0 { true } else { false } }) else { return }
        #expect(began == last)
        await rig.end()
    }

    @Test("Held up more than a minute ago, or never: lost after fifteen seconds as before", arguments: [true, false])
    func longAgo(wasHeldUp: Bool) async throws {
        let standstill = Standstill()
        let rig = try await Self.watching(after: standstill)
        if wasHeldUp { standstill.ends(at: rig.clock.uptime - 60) }
        await rig.gateway.hang()
        var lostAt: Int?
        try await Self.pass(25, on: rig) { second in
            if lostAt == nil, await !Self.isUp(rig) { lostAt = second }
        }
        #expect((15...17).contains(try #require(lostAt)), "\(lostAt ?? 0)")
        await rig.end()
    }

    @Test("A standstill counts from its end, and is 0 seconds old while it lasts")
    func standstillAge() {
        let standstill = Standstill()
        #expect(standstill.age(at: 100) == nil)
        standstill.begins()
        #expect(standstill.age(at: 100) == 0)
        standstill.ends(at: 105)
        #expect(standstill.age(at: 112) == 7)
        standstill.ends(at: 101)
        #expect(standstill.age(at: 112) == 7)
        standstill.begins()
        #expect(standstill.age(at: 300) == 0)
    }

    // MARK: - Nothing is ended twice (`REH-X11`, `REH-C7`)

    @Test("A line that is given back while IB's servers are away is ended once, when they are back")
    func endedOnce() async throws {
        let rig = try await Self.watching()
        try await Self.openLine(rig)
        await rig.gateway.loseServer()
        _ = try await rig.log.first { if case .connectivityLost = $0 { true } else { false } }
        try await rig.client.unsubscribeMarketData(target: Self.nvda)
        _ = try await rig.heard()
        #expect(await rig.gateway.requests(named: "CancelMarketData").isEmpty)
        await rig.gateway.restoreServer(keepingData: true)
        _ = await rig.gateway.waitForRequest("CancelMarketData")
        _ = try await rig.heard()
        #expect(await rig.gateway.requests(named: "CancelMarketData").count == 1)
        await rig.end()
    }

    @Test("A question for contract details that is taken back before its turn is neither asked nor ended")
    func neverAsked() async throws {
        var configuration = MockGatewayRig.wideOpen()
        configuration.pacing.initialMaxMessagesPerSecond = 4
        let rig = await MockGatewayRig(configuration: configuration)
        _ = try await rig.client.connect()
        let contract = IBContractMapper.wire(try Contract.stock("NVDA"))
        let questions = (0..<12).map { _ in Task { try await rig.client.fetchContractDetails(contract) } }
        try? await Task.sleep(for: .milliseconds(50))
        for question in questions { question.cancel() }
        try await Self.pass(20, on: rig)
        let asked = await rig.gateway.requests(named: "ContractDataRequest").compactMap { $0.integer("reqId") }
        let ended = await rig.gateway.requests(named: "CancelContractData").compactMap { $0.integer("reqId") }
        #expect(asked.count < 12 && Set(ended).isSubset(of: asked) && Set(ended).count == ended.count)
        await rig.end()
    }

    // MARK: - The mock (`REH-X18`)

    @Test("A Gateway that sleeps sends no price, and it comes when it wakes")
    func asleep() async throws {
        let rig = try await Self.watching()
        try await Self.openLine(rig)
        await rig.gateway.hang()
        let before = await rig.log.count
        await rig.gateway.trade("NVDA", price: 170)
        try? await Task.sleep(for: .milliseconds(30))
        #expect(await rig.log.count == before)
        await rig.gateway.resume()
        _ = try await rig.log.first(from: before) { event in
            if case .wireEvent(.tickPrice(let tick)) = event { tick.price == 170 } else { false }
        }
        await rig.end()
    }

    @Test("While IBKR's servers are away a question without an answer is no reason to ask")
    func noQuestionWithoutServers() async throws {
        let rig = try await Self.watching()
        try await Self.openLine(rig)
        await rig.gateway.loseServer()
        try await Self.pass(1, on: rig)
        let before = await Self.beats(rig)
        await rig.client.askWhetherItIsThere("a question got no answer in time")
        try await Self.pass(12, on: rig)
        #expect(await Self.beats(rig) == before)
        #expect(await Self.isUp(rig))
        await rig.end()
    }

    @Test("With the farm off no price comes, and with IB's servers away no order is filled before they are back")
    func mockStandsStill() async throws {
        let rig = try await Self.watching()
        try await Self.openLine(rig)
        await rig.gateway.setPriceFarm(isConnected: false)
        let silent = try await rig.heard { await rig.gateway.trade("NVDA", price: 190) }
        #expect(!silent.contains { if case .tickPrice = $0 { true } else { false } })
        await rig.gateway.setPriceFarm(isConnected: true)
        let heard = try await rig.heard { await rig.gateway.trade("NVDA", price: 191) }
        #expect(heard.contains { if case .tickPrice = $0 { true } else { false } })

        await rig.gateway.loseServer()
        let before = await rig.gateway.book.fills.count
        for price in [100.0, 300, 50, 400] { await rig.gateway.trade("NVDA", price: price) }
        #expect(await rig.gateway.book.fills.count == before)
        await rig.end()
    }
}
