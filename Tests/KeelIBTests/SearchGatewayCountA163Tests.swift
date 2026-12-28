import Foundation
import Testing
@testable import KeelCore
import KeelDomain
@testable import KeelIB
@testable import KeelMock
import KeelStorage

/// A163: MockGateway request count tests — typing `portfolio` asks IB Gateway no more often than typing any nine letters,
/// and quotes are requested for shown symbol rows only.
@Suite("A163: search requests at MockGateway", .timeLimit(.minutes(2)))
@MainActor
struct SearchGatewayCountA163Tests {
    private func makeDesk() async throws -> (rig: BrokerRig, store: KeelStore, root: URL) {
        let rig = await BrokerRig()
        let (store, root) = try await KeelStore.makeIsolated(broker: rig.broker, clock: rig.clock)
        try await store.start()
        return (rig, store, root)
    }

    private func teardown(_ desk: (rig: BrokerRig, store: KeelStore, root: URL)) async {
        await desk.rig.gateway.resume()
        await desk.store.shutdown()
        await desk.rig.gateway.shutDown()
        try? FileManager.default.removeItem(at: desk.root)
    }

    private func typeWordLetterByLetter(_ word: String, rig: BrokerRig, store: KeelStore) async {
        rig.holdsClock(true)
        var prefix = ""
        for ch in word {
            prefix.append(ch)
            _ = store.searchSymbolsForPalette(prefix)
            rig.clock.advance(by: .milliseconds(100))
            await Task.yield()
        }
        rig.holdsClock(false)
        // Let any final paced request leave and settle.
        rig.clock.advance(by: .seconds(2))
        await store.market.settled()
    }

    @Test("Typing 'portfolio' asks MockGateway no more often than typing any nine letters")
    func portfolioNoMoreMatchingRequestsThanNineLetters() async throws {
        let deskA = try await makeDesk()
        let startA = await deskA.rig.gateway.requests(named: "MatchingSymbolsRequest").count
        await typeWordLetterByLetter("portfolio", rig: deskA.rig, store: deskA.store)
        let portfolioRequests = await deskA.rig.gateway.requests(named: "MatchingSymbolsRequest").count - startA
        await teardown(deskA)

        let deskB = try await makeDesk()
        let startB = await deskB.rig.gateway.requests(named: "MatchingSymbolsRequest").count
        await typeWordLetterByLetter("abcdefghi", rig: deskB.rig, store: deskB.store)
        let baselineRequests = await deskB.rig.gateway.requests(named: "MatchingSymbolsRequest").count - startB
        await teardown(deskB)

        print("A163_GATEWAY_MATCHING_REQUESTS portfolio=\(portfolioRequests) baseline=\(baselineRequests)")
        #expect(portfolioRequests <= baselineRequests, "portfolio=\(portfolioRequests) exceeded baseline=\(baselineRequests)")
    }

    @Test("Prices in search are requested for shown symbol rows only (zero for place-only results)")
    func pricesAskedOnlyForShownSymbols() async throws {
        let desk = try await makeDesk()

        // Let initial workspace subscriptions settle.
        desk.rig.clock.advance(by: .seconds(1))
        await desk.store.market.settled()
        let marketDataBeforePlaces = await desk.rig.gateway.requests(named: "MarketDataRequest").count

        // Place-only query ("portfolio"): zero symbol rows -> zero new MarketDataRequest calls.
        var palette = try #require(desk.store.commandPalette())
        palette.type("portfolio")
        #expect(palette.rows.allSatisfy { $0.contract == nil })
        desk.store.askForPricesInSearch(of: palette.rows.compactMap(\.contract))
        desk.rig.clock.advance(by: .milliseconds(500))
        await desk.store.market.settled()
        let marketDataAfterPlaces = await desk.rig.gateway.requests(named: "MarketDataRequest").count
        let extra = await desk.rig.gateway.requests(named: "MarketDataRequest").dropFirst(marketDataBeforePlaces)
            .map { "\($0.group("contract")?.text("symbol") ?? "?") \($0.group("contract")?.text("secType") ?? "")" }
        #expect(marketDataAfterPlaces == marketDataBeforePlaces, "Place-only results must not request quotes; asked for \(extra)")

        // Mixed query with a fresh symbol ("KO") from MockGateway not already subscribed: asks only for shown symbol rows.
        _ = desk.store.searchSymbolsForPalette("ko")
        try await desk.rig.until("KO search answered") {
            if case .ready(let found, _) = desk.store.symbolSearchReading("ko") {
                return found.contains { $0.symbol == "KO" }
            }
            return false
        }
        let koReading = desk.store.symbolSearchReading("ko")
        palette.type("ko")
        palette.receive(koReading, for: "ko")
        let shownContracts = palette.rows.compactMap(\.contract)
        #expect(shownContracts.contains { $0.symbol == "KO" })
        let beforeShown = await desk.rig.gateway.requests(named: "MarketDataRequest").count
        desk.store.askForPricesInSearch(of: shownContracts)
        try await desk.rig.until("KO market data requested") {
            await desk.rig.gateway.requests(named: "MarketDataRequest").contains { $0.group("contract")?.text("symbol") == "KO" }
        }
        let added = await desk.rig.gateway.requests(named: "MarketDataRequest").dropFirst(beforeShown)
        let askedSymbols = Set(added.compactMap { $0.group("contract")?.text("symbol") })
        let shownSymbols = Set(shownContracts.map(\.symbol))
        #expect(askedSymbols.isSubset(of: shownSymbols), "Requested symbols \(askedSymbols) must be subset of shown \(shownSymbols)")

        // Clearing search cancels search price asks without sending extra requests.
        desk.store.askForPricesInSearch(of: [])
        await desk.store.market.settled()
        print("A163_GATEWAY_QUOTES placesDelta=\(marketDataAfterPlaces - marketDataBeforePlaces) shownAsked=\(askedSymbols.sorted())")
        await teardown(desk)
    }
}
