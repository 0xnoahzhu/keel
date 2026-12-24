import Foundation
@testable import KeelIB
import KeelMock
import KeelTestSupport
import KeelWire
import Testing
@testable import KeelDomain

/// What the paper Gateway showed on the first day, and what the fourth reading found (`PLAN.md` A115).
@Suite("A115: the first day on paper", .timeLimit(.minutes(2)))
struct FirstDayOnPaperTests {
    private static let apple = BrokerRig.apple

    @Test("One headline that comes over two feeds stands once, with the first of them")
    func headlineOnce() async throws {
        let rig = try await BrokerRig.connected()
        await rig.broker.subscribeQuotes([Self.apple])
        try await rig.until("the line is open") {
            await rig.gateway.requests(named: "MarketDataRequest").contains { $0.group("contract")?.integer("conId") == 265_598 }
        }
        let start = await rig.log.count
        func tell(_ provider: String, _ article: String, _ text: String) async {
            await rig.gateway.publish(WireHeadline(at: rig.clock.now, provider: provider, article: article, text: text, symbols: ["AAPL"], body: "-"))
        }
        await tell("BRFG", "BRFG$one", "Apple rises")
        await tell("BRFUPDN", "BRFUPDN$one", "Apple rises")
        await tell("BRFG", "BRFG$two", "Apple falls")
        _ = try await rig.log.first(from: start) { if case .headlineReceived(let new) = $0, new.headline == "Apple falls" { true } else { nil } }
        let told = await rig.log.since(start).compactMap { if case .headlineReceived(let new) = $0 { new } else { nil } }
        #expect(told.map(\.headline) == ["Apple rises", "Apple falls"] && told.first?.providerCode == "BRFG", "\(told.map(\.id))")
        await rig.end()
    }

    @Test("Prices that came before anybody listened are told to the one who comes")
    func quotesAreToldAgain() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.quote("AAPL", bid: 221.20, ask: 221.30)
        await rig.broker.subscribeQuotes([Self.apple])
        _ = try await rig.log.first(from: 0) { if case .quoteUpdated(_, let quote) = $0, quote.bid == 221.20 { true } else { nil } }
        let late = Task { () -> Double? in
            for await event in rig.broker.events() {
                if case .quoteUpdated(_, let quote) = event, quote.symbol == "AAPL" { return quote.bid }
            }
            return nil
        }
        #expect(await late.value == 221.20)
        await rig.end()
    }

    @Test("An index that needs a subscription is asked for as delayed at once, and has a price")
    func indexIsDelayed() async throws {
        let rig = try await BrokerRig.connected()
        await rig.gateway.setAccess("SPX", .delayed)
        let index = try #require(try await rig.broker.searchSymbols(query: "SPX").first { $0.contract.kind == .index }).contract
        let quote: Quote = try await rig.after { await rig.broker.subscribeQuotes([index]) } until: {
            if case .quoteUpdated(_, let quote) = $0, quote.symbol == "SPX", quote.feedKind.isDelayed, quote.last != nil || quote.previousClose != nil {
                quote
            } else { nil }
        }
        #expect(quote.symbol == "SPX")
        await rig.end()
    }

    @Test("JN4-F1: switched off in IB Gateway while Keel is connected, Read-Only leaves without a new connection")
    func readOnlyGoesAway() async throws {
        let rig = try await BrokerRig.connected(configure: { $0.openOrdersInterval = 5 })
        await rig.gateway.setReadOnly(true)
        await rig.broker.disconnect()
        try await rig.broker.connect()
        #expect(await rig.broker.gatewayInfo().isReadOnlyAPI)
        let connections = await rig.gateway.requests(named: "StartApiRequest").count
        let start = await rig.log.count
        await rig.gateway.setReadOnly(false)
        _ = try await rig.log.first(from: start) { if case .gatewayInfoUpdated(let info) = $0, !info.isReadOnlyAPI { true } else { nil } }
        #expect(await rig.gateway.requests(named: "StartApiRequest").count == connections)
        await rig.end()
    }

    @Test("JN4-F2: IBKR away at the first connection: when it is back the account is loaded, whatever Reconnect automatically says", arguments: [
        true, false
    ])
    func serversComeBack(reconnects: Bool) async throws {
        let rig = await BrokerRig(configure: { $0.autoReconnect = reconnects })
        await rig.gateway.loseServer()
        try? await rig.broker.connect()
        #expect(await !rig.broker.connectionState().isConnected)
        await rig.gateway.restoreServer(keepingData: true)
        // The store tries again while the broker is loading: it joins.
        try? await rig.broker.connect()
        try await rig.until("the account is there") { await rig.broker.connectionState().isConnected }
        #expect(await rig.gateway.requests(named: "StartApiRequest").count <= 2)
        await rig.end()
    }

    @Test("JN4-L1: a scan without an answer is ended at IBKR, once")
    func scanIsEnded() async throws {
        let rig = try await BrokerRig.connected(configureClient: { $0.requestAnswerSeconds = 60 })
        await rig.gateway.interruptNext("ScannerSubscriptionRequest", .silence)
        await #expect(throws: (any Error).self) { try await rig.broker.runScanner(code: "TOP_PERC_GAIN", limit: 10) }
        try await rig.until("its end is there") { await rig.gateway.requests(named: "CancelScannerSubscription").count == 1 }
        #expect(try await !rig.broker.runScanner(code: "TOP_PERC_GAIN", limit: 10).isEmpty)
        await rig.end()
    }

    @Test("JN4-L4: a stock has its facts although the history does not say what it costs to borrow it")
    func factsDoNotWaitForTheFee() async throws {
        let rig = try await BrokerRig.connected()
        // The hours of the contract can be a question to the history of their own: they are there before it falls silent.
        let known = try #require(try await rig.broker.searchSymbols(query: "AAPL").first { $0.contract.conId == 265_598 }).contract
        _ = await rig.broker.schedule(for: known)
        await rig.gateway.interruptNext("HistoricalDataRequest", .silence)
        let facts = try await rig.broker.contractMetadata(for: Self.apple)
        #expect(facts.contract.conId == 265_598 && facts.isBorrowFeeOpen == true && facts.borrowFeeRate == nil)
        await rig.end()
    }

    @Test("JN4-L-X2: news providers that do not answer are not an empty list of headlines")
    func headlinesWithoutProviders() async throws {
        let rig = try await BrokerRig.connected(configure: { $0.answerSeconds = 20 })
        await rig.gateway.interruptNext("NewsProvidersRequest", .silence)
        await #expect(throws: BrokerError.self) { try await rig.broker.headlines(symbol: "AAPL", limit: 10) }
        #expect(try await !rig.broker.headlines(symbol: "AAPL", limit: 10).isEmpty)
        await rig.end()
    }
}
