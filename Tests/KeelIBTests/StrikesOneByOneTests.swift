import Foundation
import Synchronization
import Testing
@testable import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage
import KeelWire

/// The chain over a gateway that takes its time as the real one did on Dec 24 (`GATEWAY-FACTS.md`): 1.8 s for the strikes, 2 s for the
/// contracts at one, 1.4 s for "no such strike", 2.1 s for a price, and more than a minute for a whole expiration. The test moves the clock.
@Suite("A113: the strikes are asked for one by one", .timeLimit(.minutes(4)))
@MainActor
struct StrikesOneByOneTests {
    private static let spot = 221.26

    private nonisolated static func slow() -> MockGateway.Timing {
        var timing = MockGateway.Timing.immediate
        let recorded = MockGateway.Timing.recorded
        timing.optionParameters = recorded.optionParameters
        timing.optionStrike = recorded.optionStrike
        timing.optionRefusal = recorded.optionRefusal
        timing.optionQuote = recorded.optionQuote
        timing.wholeExpiration = recorded.wholeExpiration
        return timing
    }

    /// One expiry with a strike every five dollars and one with every dollar: the Gateway names those of both for each of them.
    private struct Day {
        var scenario = WireScenarioBuilder.paperDay()
        let wide: String
        let narrow: String

        init() throws {
            let apple = try #require(scenario.instrument("AAPL"))
            let today = TradeDate(easternCalendarDateOf: scenario.moment).yyyymmdd
            let place = try #require(scenario.chains.firstIndex { $0.underlying == apple.id })
            let expiries = scenario.chains[place].expirations.filter { $0 > today }
            (wide, narrow) = (expiries[1], expiries[2])
            for expiry in scenario.chains[place].expirations { scenario.chains[place].strikes[expiry] = stride(from: 170.0, through: 270, by: 5).map(\.self) }
            scenario.listEveryDollar(of: "AAPL", on: narrow, 180...260)
        }
    }

    private actor Shelf: OptionListingKeeper {
        private(set) var kept: [String: OptionListing] = [:]
        func listing(of symbol: String, expiry: String, on tradeDate: TradeDate) -> OptionListing? {
            kept["\(symbol) \(expiry)"].flatMap { $0.tradeDate == tradeDate ? $0 : nil }
        }
        func keep(_ listing: OptionListing) { kept["\(listing.symbol) \(listing.expiry)"] = listing }
    }

    // MARK: - Time

    /// Moves the clock on until `isTrue`, a tenth of a second at a time, and lets everybody finish what a step sets going.
    /// Returns the seconds it took on that clock.
    @discardableResult
    private static func seconds(
        _ rig: BrokerRig, atMost limit: Double, until isTrue: () async throws -> Bool
    ) async throws -> Double {
        rig.holdsClock(true)
        let start = rig.clock.now
        try await settle(rig)
        while try await !isTrue(), rig.clock.now.timeIntervalSince(start) < limit {
            rig.clock.advance(by: .milliseconds(100))
            try await settle(rig)
        }
        return rig.clock.now.timeIntervalSince(start)
    }

    private static func settle(_ rig: BrokerRig) async throws {
        var last = (-1, -1)
        var quiet = 0
        while quiet < 3 {
            try await Task.sleep(for: .milliseconds(4))
            let now = (await rig.gateway.requests.count, await rig.log.count)
            quiet = now == last ? quiet + 1 : 0
            last = now
        }
    }

    // MARK: - What was asked

    /// The questions about options that do not name one by its number, as those about the positions do.
    private static func questions(_ rig: BrokerRig) async -> [WireMessage] {
        await rig.gateway.requests(named: "ContractDataRequest").compactMap { $0.group("contract") }
            .filter { $0.text("secType") == "OPT" && ($0.integer("conId") ?? 0) == 0 }
    }

    /// Nobody may ask for a whole expiration: that question has neither a strike nor a number.
    private static func expectNoWholeExpiration(_ rig: BrokerRig, sourceLocation: SourceLocation = #_sourceLocation) async {
        let whole = await questions(rig).filter { (Double($0.text("strike")) ?? 0) == 0 }
        #expect(whole.isEmpty, "a whole expiration was asked for", sourceLocation: sourceLocation)
    }

    private nonisolated static func connected(_ day: Day, keeper: Shelf? = nil, optionAnswerSeconds: Double = 1_000_000) async throws -> BrokerRig {
        let rig = try await BrokerRig.connected(day.scenario, configure: { $0.optionAnswerSeconds = optionAnswerSeconds }, listings: keeper)
        await rig.gateway.setTiming(slow())
        return rig
    }

    /// Not connected yet, with the usual limit for an answer about an option.
    private nonisolated static func apart(_ scenario: WireScenario) async -> BrokerRig {
        let rig = await BrokerRig(scenario, configure: { $0.optionAnswerSeconds = 10 })
        await rig.gateway.setTiming(slow())
        return rig
    }

    // MARK: - The page

    @Test("The rows around the price have their first prices within four seconds, and within one when the expiry was seen before")
    func withinFourSeconds() async throws {
        let day = try Day()
        let rig = try await Self.connected(day)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-strikes")
        defer { try? FileManager.default.removeItem(at: folder) }
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder))
        await hub.start()
        hub.setNeeds([.quote(BrokerRig.apple), .expirations("AAPL")], for: .optionChain)
        try await rig.until("the page of the stock") { hub.quote(BrokerRig.apple).value?.last != nil && hub.expirations("AAPL").value != nil }

        func rows(_ expiry: String) -> [OptionChainRow] { hub.chain("AAPL", expiry: expiry).value?.chain.rows ?? [] }
        // What the table does: a line for every row in sight, whatever is known of its strike.
        func look(at expiry: String) throws {
            let near = rows(expiry).map(\.strike).sorted { abs($0 - Self.spot) < abs($1 - Self.spot) }.prefix(20)
            let options = try near.flatMap { strike in
                try [OptionRight.call, .put].map { try Contract.option(underlying: "AAPL", expiry: expiry, strike: strike, right: $0) }
            }
            hub.setNeeds([.quote(BrokerRig.apple), .expirations("AAPL"), .chain("AAPL", expiry: expiry)] + options.map { .quote($0) }, for: .optionChain)
        }
        // The nearest strikes this expiry really has.
        func havePrices(_ expiry: String, _ strikes: [Double]) -> Bool {
            strikes.allSatisfy { strike in
                rows(expiry).first { $0.strike == strike }.map { !$0.isBeingLookedUp && $0.call.bid != nil && $0.put.bid != nil } ?? false
            }
        }
        let wide = [215.0, 220, 225, 230]
        let first = try await Self.seconds(rig, atMost: 60) {
            try look(at: day.wide)
            return havePrices(day.wide, wide)
        }
        #expect(first < 4, "\(first) s")
        let narrow = [219.0, 220, 221, 222, 223]
        let second = try await Self.seconds(rig, atMost: 60) {
            try look(at: day.narrow)
            return havePrices(day.narrow, narrow)
        }
        #expect(second < 4, "\(second) s")
        let again = try await Self.seconds(rig, atMost: 60) {
            try look(at: day.wide)
            return havePrices(day.wide, wide)
        }
        #expect(again < 1, "\(again) s")
        await Self.expectNoWholeExpiration(rig)

        // In the end only the strikes stand there that the expiry has, and the step between them is theirs.
        try await Self.seconds(rig, atMost: 60) { hub.chain("AAPL", expiry: day.wide).value?.chain.isBeingLookedUp == false }
        #expect(rows(day.wide).map(\.strike) == stride(from: 170.0, through: 270, by: 5).map(\.self))
        #expect(hub.chain("AAPL", expiry: day.wide).value?.chain.strikeStep == 5)
        await hub.stop()
        await rig.end()
    }

    @Test("Until IBKR has answered a row says so and no option of it exists; the strikes around the price come first")
    func rowsInDoubt() async throws {
        let day = try Day()
        let rig = try await Self.connected(day)
        let shown = Mutex<[OptionChainSnapshot]>([])
        let isDone = Mutex(false)
        let reading = Task {
            for try await snapshot in rig.broker.optionChainUpdates(underlying: "AAPL", expiryId: day.wide) { shown.withLock { $0.append(snapshot) } }
            isDone.withLock { $0 = true }
        }
        try await Self.seconds(rig, atMost: 30) { shown.withLock { !$0.isEmpty } }
        let first = try #require(shown.withLock { $0.first })
        let union = Set(stride(from: 170.0, through: 270, by: 5)).union((180...260).map(Double.init))
        #expect(Set(first.rows.map(\.strike)) == union && first.rows.allSatisfy { $0.isBeingLookedUp && $0.callContract == nil })
        #expect(first.chain.listedStrikes.isEmpty)
        let asked = await Self.questions(rig).compactMap { Double($0.text("strike")) }
        #expect(asked.count == IBBroker.strikesAtFirst)
        #expect(Set(asked) == Set(union.sorted { abs($0 - Self.spot) < abs($1 - Self.spot) }.prefix(asked.count)))
        #expect(await Self.questions(rig).allSatisfy { $0.text("right").isEmpty || $0.text("right") == "0" || $0.text("right") == "?" })

        try await Self.seconds(rig, atMost: 60) { isDone.withLock { $0 } }
        let last = try #require(shown.withLock { $0.last })
        #expect(!last.chain.isBeingLookedUp && last.rows.map(\.strike) == stride(from: 170.0, through: 270, by: 5).map(\.self))
        #expect(last.rows.allSatisfy { $0.callContract?.conId != nil && $0.putContract?.conId != nil })
        // A strike goes, and none that is there ever goes and comes back.
        let counts = shown.withLock { $0.map(\.rows.count) }
        #expect(counts == counts.sorted(by: >), "\(counts)")
        // Each one was asked for once.
        let all = await Self.questions(rig).compactMap { Double($0.text("strike")) }
        #expect(Set(all) == union && all.count == union.count)
        _ = try await reading.value
        await rig.end()
    }

    @Test("Where IBKR gives no price of the stock the strikes do not wait eleven seconds for one, and a price that comes late is taken")
    func withoutAPrice() async throws {
        let day = try Day()
        let rig = try await Self.connected(day)
        await rig.gateway.setAccess("AAPL", .none)
        var timing = Self.slow()
        timing.snapshotEnd = 11
        await rig.gateway.setTiming(timing)
        let shown = Mutex<[OptionChainSnapshot]>([])
        let isDone = Mutex(false)
        let reading = Task {
            for try await snapshot in rig.broker.optionChainUpdates(underlying: "AAPL", expiryId: day.wide) { shown.withLock { $0.append(snapshot) } }
            isDone.withLock { $0 = true }
        }
        let took = try await Self.seconds(rig, atMost: 30) { shown.withLock { !$0.isEmpty } }
        #expect(took < 3.5, "\(took) s")
        #expect(try await Self.seconds(rig, atMost: 60) { isDone.withLock { $0 } } < 60)
        #expect(shown.withLock { $0.last?.rows.count } == 21)
        _ = try await reading.value
        await rig.end()
    }

    @Test("An expiry that was left before all its strikes were known goes on around the price of now")
    func leftAndOpenedAgain() async throws {
        let day = try Day()
        let rig = try await Self.connected(day)
        await rig.broker.subscribeQuotes([BrokerRig.apple])
        func price() async -> Double? {
            await rig.log.all.reversed().lazy.compactMap { event -> Double? in
                if case .quoteUpdated(BrokerRig.apple.id, let quote) = event { quote.last } else { nil }
            }.first
        }
        try await Self.seconds(rig, atMost: 10) { await price() != nil }
        let first = Task { for try await _ in rig.broker.optionChainUpdates(underlying: "AAPL", expiryId: day.wide) {} }
        try await Self.seconds(rig, atMost: 30) { await Self.questions(rig).count >= IBBroker.strikesAtFirst }
        first.cancel()
        _ = try? await first.value
        try await Self.seconds(rig, atMost: 3) { false }
        let before = await Self.questions(rig).count
        #expect(before == IBBroker.strikesAtFirst, "nothing more is asked for nobody")
        await rig.gateway.trade("AAPL", price: 256)
        try await Self.seconds(rig, atMost: 10) { await price() == 256 }
        let shown = Mutex<[OptionChainSnapshot]>([])
        let second = Task {
            for try await snapshot in rig.broker.optionChainUpdates(underlying: "AAPL", expiryId: day.wide) { shown.withLock { $0.append(snapshot) } }
        }
        try await Self.seconds(rig, atMost: 30) { await Self.questions(rig).count > before }
        #expect(shown.withLock { $0.first?.chain.spot } == 256)
        let next = await Self.questions(rig).dropFirst(before).compactMap { Double($0.text("strike")) }
        #expect(next.contains(256) && !next.contains(180), "\(next)")
        second.cancel()
        _ = try? await second.value
        await rig.end()
    }

    // MARK: - What stays

    @Test("What was learnt stays for the trade date, over a new start too; the next one finds a strike that has been listed since")
    func staysForTheDay() async throws {
        let day = try Day()
        let shelf = Shelf()
        let rig = try await Self.connected(day, keeper: shelf)
        let first = Task { try await rig.broker.optionChain(underlying: "AAPL", expiryId: day.wide) }
        try await Self.seconds(rig, atMost: 60) { await shelf.kept["AAPL \(day.wide)"]?.isWhole == true }
        #expect(try await first.value.rows.count == 21)
        let count = await Self.questions(rig).count
        #expect(try await rig.broker.optionChain(underlying: "AAPL", expiryId: day.wide).rows.count == 21)
        #expect(await Self.questions(rig).count == count)
        await rig.end()

        // A new start on the same day: not one question.
        let next = try await Self.connected(day, keeper: shelf)
        let chain = try await next.broker.optionChain(underlying: "AAPL", expiryId: day.wide).chain
        #expect(chain.rows.count == 21 && !chain.isBeingLookedUp && chain.rows.allSatisfy { $0.callContract?.conId != nil })
        #expect(await Self.questions(next).isEmpty)
        #expect(await next.gateway.requests(named: "SecDefOptParamsRequest").isEmpty)
        // An option at a strike that does not exist is said to be missing without a question.
        await #expect(throws: (any Error).self) {
            _ = try await next.broker.contractMetadata(for: .option(underlying: "AAPL", expiry: day.wide, strike: 221, right: .call))
        }
        #expect(await Self.questions(next).isEmpty)
        await next.end()

        // The next trade date, with a strike more.
        var later = day
        later.scenario.moment = day.scenario.moment.addingTimeInterval(86_400)
        let place = try #require(later.scenario.chains.firstIndex { $0.strikes[day.wide]?.count == 21 })
        later.scenario.chains[place].strikes[day.wide]?.append(222)
        let third = try await Self.connected(later, keeper: shelf)
        let reading = Task { try await third.broker.optionChain(underlying: "AAPL", expiryId: day.wide) }
        try await Self.seconds(third, atMost: 60) { await shelf.kept["AAPL \(day.wide)"].map { $0.isWhole && $0.contracts.count == 44 } ?? false }
        #expect(try await reading.value.rows.map(\.strike).contains(222))
        await third.end()
    }

    // MARK: - A question that hangs

    @Test("Behind a question that hangs an exact option is asked for twice and then said to be without an answer; a stock is not held up")
    func hangs() async throws {
        let day = try Day()
        let rig = try await Self.connected(day, optionAnswerSeconds: 10)
        rig.holdsClock(true)
        // Another program asks for a whole expiration, which Keel itself never does.
        let client = rig.client
        let whole = IBWireContract(symbol: "AAPL", secType: "OPT", lastTradeDateOrContractMonth: day.narrow, exchange: "SMART", currency: "USD")
        let hanging = Task { try await client.fetchContractDetails(whole, within: 500) }
        try await Self.settle(rig)
        let option = try Contract.option(underlying: "AAPL", expiry: day.narrow, strike: 221, right: .call)
        let answer = Mutex<Result<ContractMetadata, any Error>?>(nil)
        let exact = Task {
            let found: Result<ContractMetadata, any Error>
            do { found = .success(try await rig.broker.contractMetadata(for: option)) } catch { found = .failure(error) }
            answer.withLock { $0 = found }
        }
        // The stock and another stock's options do not wait.
        let stock = Mutex(false)
        let other = Task {
            _ = try await rig.broker.contractMetadata(for: .stock("NVDA"))
            stock.withLock { $0 = true }
        }
        #expect(try await Self.seconds(rig, atMost: 60) { stock.withLock { $0 } } < 1)
        let waited = try await Self.seconds(rig, atMost: 60) { answer.withLock { $0 != nil } }
        #expect(waited > 19 && waited < 22, "\(waited) s")
        guard case .failure(let error as BrokerError)? = answer.withLock({ $0 }) else {
            Issue.record("the option was found behind a question that hangs")
            return
        }
        #expect(error == .noAnswerInTime)
        #expect(await Self.questions(rig).filter { Double($0.text("strike")) == 221 }.count == 2)
        // The Gateway goes on after a good minute, and so does Keel.
        try await Self.seconds(rig, atMost: 80) { false }
        let after = Task { try await rig.broker.contractMetadata(for: option) }
        let found = Mutex(false)
        let watch = Task {
            _ = try await after.value
            found.withLock { $0 = true }
        }
        #expect(try await Self.seconds(rig, atMost: 60) { found.withLock { $0 } } < 3)
        _ = try await (exact.value, other.value, watch.value, hanging.value)
        await rig.end()
    }

    @Test("Behind such a question the page keeps its rows in doubt, asks again by itself, and is whole when the Gateway goes on")
    func pageAsksAgain() async throws {
        let day = try Day()
        let rig = try await Self.connected(day, optionAnswerSeconds: 10)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-strikes")
        defer { try? FileManager.default.removeItem(at: folder) }
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder))
        await hub.start()
        hub.setNeeds([.quote(BrokerRig.apple), .expirations("AAPL")], for: .optionChain)
        try await rig.until("the page of the stock") { hub.quote(BrokerRig.apple).value?.last != nil && hub.expirations("AAPL").value != nil }
        rig.holdsClock(true)
        await rig.gateway.hangOptions(of: ["AAPL"], for: 71)
        hub.setNeeds([.quote(BrokerRig.apple), .expirations("AAPL"), .chain("AAPL", expiry: day.wide)], for: .optionChain)
        var chain: OptionChain? { hub.chain("AAPL", expiry: day.wide).value?.chain }
        #expect(try await Self.seconds(rig, atMost: 30) { chain != nil } < 3)
        // Every strike has been asked for twice in vain by now; the rows stand, and no error takes their place.
        try await Self.seconds(rig, atMost: 60) { false }
        #expect(chain?.rows.isEmpty == false && chain?.isBeingLookedUp == true && hub.chain("AAPL", expiry: day.wide).error == nil)
        // The first pauses are short enough that it is whole soon after the Gateway goes on.
        let took = try await Self.seconds(rig, atMost: 400) { chain?.isBeingLookedUp == false }
        #expect(took < 120, "\(took) s")
        #expect(chain?.rows.map(\.strike) == stride(from: 170.0, through: 270, by: 5).map(\.self))
        await Self.expectNoWholeExpiration(rig)
        await hub.stop()
        await rig.end()
    }

    @Test("A held option that IBKR does not name for a minute holds up neither the account nor the prices of the stocks")
    func accountIsNotHeldUp() async throws {
        let day = try Day()
        var scenario = day.scenario
        let held = try #require(scenario.option("AAPL", day.narrow, 230, isCall: true))
        scenario.positions.append(WirePosition(conId: held.id, quantity: 3, averageCost: 120))
        let rig = await Self.apart(scenario)
        await rig.gateway.hangOptions(of: ["AAPL", "NVDA", "SPY", "TSLA"], for: 71)
        let isThere = Mutex(false)
        let connecting = Task {
            try await rig.broker.connect()
            isThere.withLock { $0 = true }
        }
        let took = try await Self.seconds(rig, atMost: 100) { isThere.withLock { $0 } }
        #expect(took < 8, "\(took) s")
        try await connecting.value
        await rig.broker.subscribeQuotes([BrokerRig.apple])
        let price = try await Self.seconds(rig, atMost: 60) {
            await rig.log.all.contains { if case .quoteUpdated(BrokerRig.apple.id, let quote) = $0 { quote.last != nil } else { false } }
        }
        #expect(price < 1, "\(price) s")
        await rig.end()
    }

    @Test("The mock gives sixty contracts of a whole expiration and then hangs, as the Gateway did")
    func mockHangs() async throws {
        let day = try Day()
        let rig = try await Self.connected(day)
        rig.holdsClock(true)
        let client = rig.client
        let rows = Mutex(0)
        let whole = IBWireContract(symbol: "AAPL", secType: "OPT", lastTradeDateOrContractMonth: day.narrow, exchange: "SMART", currency: "USD")
        let question = Task {
            let found = try await client.fetchContractDetails(whole, within: 500)
            rows.withLock { $0 = found.count }
        }
        let waited = try await Self.seconds(rig, atMost: 100) { rows.withLock { $0 > 0 } }
        #expect(waited > 70 && waited < 73 && rows.withLock { $0 } == 162, "\(waited) s")
        try await question.value
        await rig.end()
    }

    // MARK: - Quotes by description

    @Test("The line of a strike that does not exist is free again, and the price of one that does proves it")
    func linesByDescription() async throws {
        let day = try Day()
        let rig = try await Self.connected(day)
        let missing = try Contract.option(underlying: "AAPL", expiry: day.wide, strike: 221, right: .call)
        let there = try Contract.option(underlying: "AAPL", expiry: day.wide, strike: 220, right: .call)
        await rig.broker.subscribeQuotes([missing, there])
        let took = try await Self.seconds(rig, atMost: 30) {
            await rig.log.all.contains { if case .quoteUpdated(there.id, let quote) = $0 { quote.bid != nil } else { false } }
        }
        #expect(took < 2.5, "\(took) s")
        #expect(await Self.questions(rig).isEmpty, "a price does not wait for the number")
        try await Self.seconds(rig, atMost: 30) { await rig.client.currentDataBudget().marketDataLinesUsed == 1 }
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 1)
        // Nothing is ended that has ended itself, and the reader who goes leaves nothing behind.
        await rig.broker.unsubscribeQuotes([missing, there])
        try await Self.seconds(rig, atMost: 5) { await rig.client.currentDataBudget().marketDataLinesUsed == 0 }
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 0)
        await rig.end()
    }
}

extension MockGateway {
    /// As if another program had asked for a whole expiration of these stocks just now.
    fileprivate func hangOptions(of symbols: [String], for seconds: Double) {
        for symbol in symbols { optionsHangUntil[symbol] = clock.now.addingTimeInterval(seconds) }
    }
}
