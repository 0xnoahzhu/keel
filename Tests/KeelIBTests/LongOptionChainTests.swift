import Foundation
import Testing
@testable import KeelCore
import KeelDomain
import KeelStorage
@testable import KeelIB
@testable import KeelMock
import KeelWire

/// An expiration of 151 strikes, a dollar apart, over `IBBroker` and the mock gateway.
@Suite("G02: the option chain has every strike", .timeLimit(.minutes(2)))
struct LongOptionChainTests {
    private static let strikes = 150...300
    /// Apple stands at 221.26: both lie more than forty strikes away.
    private static let heldStrike = 265.0
    private static let orderedStrike = 176.0

    private static func scenario() throws -> (scenario: WireScenario, expiry: String) {
        var scenario = WireScenarioBuilder.paperDay()
        let apple = try #require(scenario.instrument("AAPL"))
        let today = TradeDate(easternCalendarDateOf: scenario.moment).yyyymmdd
        let chain = try #require(scenario.chains.first { $0.underlying == apple.id })
        let expiry = try #require(chain.expirations.filter { $0 > today }.dropFirst(3).first)
        scenario.listEveryDollar(of: "AAPL", on: expiry, strikes)
        let held = try #require(scenario.option("AAPL", expiry, heldStrike, isCall: true))
        scenario.positions.append(WirePosition(conId: held.id, quantity: 3, averageCost: 120))
        let ordered = try #require(scenario.option("AAPL", expiry, orderedStrike, isCall: false))
        scenario.book(77, "AAPL", "BUY", 2, "LMT", limit: 0.05, tif: "GTC", status: "Submitted")
        let apart = scenario.workingOrders.removeLast()
        scenario.workingOrders.append(WireBookedOrder(
            permId: apart.permId, clientId: apart.clientId, orderId: apart.orderId, conId: ordered.id, contract: ordered.contract(),
            order: apart.order, status: apart.status
        ))
        return (scenario, expiry)
    }

    /// Strike and right of the options that one-time quotes were asked for, and those of standing ones.
    private static func asked(_ rig: BrokerRig, once: Bool) async -> [String] {
        await rig.gateway.requests(named: "MarketDataRequest").filter { $0.flag("snapshot") == once }.compactMap {
            guard let contract = $0.group("contract"), contract.text("secType") == "OPT" else { return nil }
            return "\(contract.integer("conId") ?? 0)"
        }
    }

    @Test("Every strike has a row as soon as the contracts are known, and no quote was asked for: that is the page's to do")
    func everyStrike() async throws {
        let (scenario, expiry) = try Self.scenario()
        let rig = try await BrokerRig.connected(scenario)
        // The page of the stock is open: the chain takes the price from its line.
        await rig.broker.subscribeQuotes([BrokerRig.apple])
        try await rig.until("the stock has a price") { await rig.log.all.contains { if case .quoteUpdated(BrokerRig.apple.id, let quote) = $0 { quote.last != nil } else { false } } }
        let listed = try await rig.broker.optionExpirations(underlying: "AAPL")
        #expect(listed.contains { $0.id == expiry })
        let chain = try await rig.broker.optionChain(underlying: "AAPL", expiryId: expiry).chain
        #expect(chain.rows.map(\.strike) == Self.strikes.map(Double.init))
        #expect(chain.strikeStep == 1 && chain.rows[chain.atmIndex].strike == 221)
        #expect(chain.rows.allSatisfy { !$0.call.hasFigures && !$0.put.hasFigures })
        #expect(chain.quote(strike: Self.heldStrike, right: .call)?.heldQuantity == 3)
        #expect(chain.quote(strike: Self.orderedStrike, right: .put)?.hasWorkingOrder == true)
        #expect(await Self.asked(rig, once: true).isEmpty)
        #expect(await Self.asked(rig, once: false).isEmpty)
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 1)
        await rig.end()
    }

    @Test("The quote of one contract is asked for once and takes no standing line")
    func quoteOnce() async throws {
        let (scenario, expiry) = try Self.scenario()
        let rig = try await BrokerRig.connected(scenario)
        let contract = try Contract.option(underlying: "AAPL", expiry: expiry, strike: Self.heldStrike, right: .call)
        let quote = try #require(await rig.broker.quoteOnce(of: contract))
        #expect(quote.bid != nil && quote.ask != nil && quote.greeks != nil)
        #expect(await Self.asked(rig, once: true).count == 1)
        #expect(await Self.asked(rig, once: false).isEmpty)
        await rig.end()
    }

    @Test("The chain has the figures of a contract that somebody follows already")
    func openLineIsUsed() async throws {
        let (scenario, expiry) = try Self.scenario()
        let rig = try await BrokerRig.connected(scenario)
        let contract = try Contract.option(underlying: "AAPL", expiry: expiry, strike: Self.heldStrike, right: .call)
        await rig.broker.subscribeQuotes([contract])
        try await rig.until("it has its Greeks") {
            await rig.log.since(0).contains {
                if case .quoteUpdated(contract.id, let quote) = $0 { quote.greeks != nil && quote.bid != nil && quote.ask != nil } else { false }
            }
        }
        let chain = try await rig.broker.optionChain(underlying: "AAPL", expiryId: expiry).chain
        #expect(chain.quote(strike: Self.heldStrike, right: .call)?.ask != nil)
        #expect(await Self.asked(rig, once: true).isEmpty)
        #expect(await Self.asked(rig, once: false).count == 1)
        await rig.end()
    }

    @Test("Rows far away get a line while they are in sight, keep their figures, and give the line back")
    @MainActor
    func linesFollowTheRows() async throws {
        let (scenario, expiry) = try Self.scenario()
        let rig = try await BrokerRig.connected(scenario)
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-chain")
        defer { try? FileManager.default.removeItem(at: folder) }
        let hub = MarketHub(broker: rig.broker, clock: rig.clock, diskStore: try DiskStore(rootDirectory: folder))
        await hub.start()
        func needs(_ strikes: ClosedRange<Int>) throws -> Set<MarketNeed> {
            Set(try strikes.flatMap { strike in
                try [OptionRight.call, .put].map {
                    MarketNeed.quote(try Contract.option(underlying: "AAPL", expiry: expiry, strike: Double(strike), right: $0))
                }
            } + [.chain("AAPL", expiry: expiry)])
        }
        func chain() -> OptionChain? { hub.chain("AAPL", expiry: expiry).value?.chain }

        hub.setNeeds(try needs(280...299), for: .optionChain)
        try await rig.until("the chain is there") { chain()?.rows.count == 151 }
        try await rig.until("the rows in sight have figures") {
            (280...299).allSatisfy { chain()?.quote(strike: Double($0), right: .put)?.bid != nil }
        }
        #expect(chain()?.quote(strike: 270, right: .call)?.ask == nil)
        #expect(await rig.client.currentDataBudget().marketDataLinesUsed == 40)

        // From one end to the other: the new rows and the old ones together are more than the Gateway has.
        hub.setNeeds(try needs(150...189), for: .optionChain)
        try await rig.until("the other end has figures") {
            (150...189).allSatisfy { chain()?.quote(strike: Double($0), right: .call)?.bid != nil }
        }
        try await rig.until("the first rows gave their lines back") { await rig.client.currentDataBudget().marketDataLinesUsed == 80 }

        hub.setNeeds([], for: .optionChain)
        try await rig.until("all lines are back") { await rig.client.currentDataBudget().marketDataLinesUsed == 0 }
        await hub.stop()
        await rig.end()
    }

    // MARK: - Option volume

    @Test("The line of a stock brings the volume of its options, calls and puts together, and the average; an index has none")
    func optionVolume() async throws {
        let scenario = WireScenarioBuilder.paperDay()
        let apple = try #require(scenario.instrument("AAPL"))
        let rig = try await BrokerRig.connected(scenario)
        let index = try #require(Contract.builtInIndices.first { $0.symbol == "SPX" })
        await rig.broker.subscribeQuotes([BrokerRig.apple, index])
        func last(_ contract: Contract) async -> Quote? {
            await rig.log.since(0).compactMap { event -> Quote? in
                if case .quoteUpdated(contract.id, let quote) = event { quote } else { nil }
            }.last
        }
        try await rig.until("both numbers are there") {
            let quote = await last(BrokerRig.apple)
            return quote?.optionVolumeToday != nil && quote?.optionVolumeAverage != nil
        }
        let quote = try #require(await last(BrokerRig.apple))
        let shares = try #require(quote.volume)
        let today = try #require(quote.optionVolumeToday)
        #expect(abs(today - shares / 90 - shares / 130) <= shares / 1_000, "Not one side alone.")
        #expect(quote.optionVolumeAverage == Int(apple.averageVolume / 60))
        try await rig.until("the index has a price") { await last(index)?.last != nil }
        let points = try #require(await last(index))
        #expect(points.optionVolumeToday == nil && points.optionVolumeAverage == nil)
        await rig.end()
    }

    @Test("One side alone is no volume of the day")
    func oneSideOfTheVolume() {
        var line = IBBroker.QuoteLine(contract: BrokerRig.apple)
        func take(_ kind: IBTickType, _ size: Decimal) {
            #expect(IBBroker.apply(.tickSize(IBTickSizeEvent(reqId: 1, tickType: kind.rawValue, size: size)), to: &line))
        }
        take(.optionCallVolume, 600)
        #expect(IBBroker.quote(of: line).optionVolumeToday == nil)
        take(.avgOptVolume, 900)
        #expect(IBBroker.quote(of: line).optionVolumeAverage == 900 && IBBroker.quote(of: line).optionVolumeToday == nil)
        take(.optionPutVolume, 400)
        #expect(IBBroker.quote(of: line).optionVolumeToday == 1_000)
    }
}
