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

    /// What the desk asks for at its start, all of it: the positions came, and each quote that the hub follows has its line at the Gateway
    /// (`A234`). The quotes of the positions are asked only when IB Gateway has named them, and a busy machine names them late.
    private func waitForTheWorkspace(_ desk: (rig: BrokerRig, store: KeelStore, root: URL)) async throws {
        let held = WireScenarioBuilder.paperDay().positions.count
        try await desk.rig.until("the positions came and every quote of the start has its line") {
            guard desk.store.livePositions.count == held else { return false }
            await desk.store.market.settled()
            let followed = desk.store.market.quoteSlotsByContractId.count
            let open = await desk.rig.gateway.openLines.count { $0.hasPrefix("quotes ") }
            return followed > 0 && open >= followed
        }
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
        try await waitForTheWorkspace(desk)
        // Nothing the clock brings may be counted as asked by the search: the test moves the clock itself.
        desk.rig.holdsClock(true)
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
        desk.rig.holdsClock(false)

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
