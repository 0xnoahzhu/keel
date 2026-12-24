import Foundation
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Strikes of which IBKR has not said yet whether the expiry has them, as the page shows them (`PLAN.md` `A113`).
@Suite("A113: a strike in doubt is no row that one can use")
@MainActor
struct StrikesInDoubtTests {
    private static let long = LongExpiry.nvidia

    private static func withPage(_ body: @MainActor (inout OptionChainViewModel, KeelStore) async throws -> Void) async throws {
        let clock = TestClock()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: SimulatedBroker(clock: clock, longExpiry: long))
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let contract = try #require(CanonicalMarket.contract(for: "NVDA"))
        _ = await store.loadOptionExpirations(for: contract)
        _ = await store.loadOptionChain(for: contract, expiryId: long.expiryId)
        var page = OptionChainViewModel(environment: try #require(store.optionChainEnvironment(for: contract)))
        _ = page.chooseExpiry(long.expiryId)
        page.setFocused(true)
        try await body(&page, store)
        await store.shutdown()
    }

    /// The same chain, in which nothing is known of the strikes that `isOpen` names, and those that `isGone` names are not there.
    static func doubted(_ snapshot: OptionChainSnapshot, isGone: (Double) -> Bool = { _ in false }, _ isOpen: (Double) -> Bool) -> OptionChainSnapshot {
        let old = snapshot.chain
        let rows = old.rows.filter { !isGone($0.strike) }.map { row in
            guard isOpen(row.strike) else { return row }
            let none = OptionChainQuote(bid: nil, ask: nil)
            return OptionChainRow(strike: row.strike, call: none, put: none, spot: old.spot, expectedMove: old.expectedMove, isBeingLookedUp: true)
        }
        return OptionChainSnapshot(
            chain: OptionChain(
                symbol: old.symbol, expiryId: old.expiryId, expiryDate: old.expiryDate, expiryLabel: old.expiryLabel, dte: old.dte, spot: old.spot,
                impliedVolatility: old.impliedVolatility, ivRank: old.ivRank, expectedMove: old.expectedMove, strikeStep: old.strikeStep, rows: rows
            ),
            historicalVolatility: snapshot.historicalVolatility, feedKind: snapshot.feedKind, asOfTimestamp: snapshot.asOfTimestamp
        )
    }

    private static func show(_ snapshot: OptionChainSnapshot, on page: inout OptionChainViewModel) {
        var environment = page.environment
        environment.chains[long.expiryId] = snapshot
        page.receive(environment)
    }

    private static func strikes(_ page: OptionChainViewModel) -> [OptionStrikeRow] {
        page.rows(width: 1_000).compactMap { if case .strike(let row) = $0 { row } else { nil } }
    }

    @Test("Such a row says that it is looked up; a click, the menu and the review do nothing with it")
    func noUse() async throws {
        try await Self.withPage { page, _ in
            let whole = try #require(page.environment.chains[Self.long.expiryId])
            let spot = whole.chain.spot
            let open = try #require(whole.chain.rows.map(\.strike).min { abs($0 - spot) < abs($1 - spot) })
            Self.show(Self.doubted(whole) { $0 == open }, on: &page)
            let row = try #require(Self.strikes(page).first { $0.id == open })
            #expect(row.isBeingLookedUp && row.help == "Asking IBKR whether this expiry has the strike\u{2026}")
            #expect((row.calls + row.puts).allSatisfy { $0.legSide == nil && $0.help == row.help })
            #expect(page.menu(strike: open, right: .call).isEmpty)
            #expect(Self.strikes(page).filter { !$0.isBeingLookedUp }.allSatisfy { row in row.calls.contains { $0.legSide != nil } })
            // Its line is asked for all the same: the price can prove that it is there.
            #expect(page.contract(strike: open, right: .call)?.option?.strike == open)
        }
    }

    @Test("The arrow keys go from one strike that exists to the next, and begin at the nearest of them")
    func keys() async throws {
        try await Self.withPage { page, _ in
            let whole = try #require(page.environment.chains[Self.long.expiryId])
            // Every second strike is in doubt.
            let all = whole.chain.rows.map(\.strike)
            let doubtful = Set(all.enumerated().filter { $0.offset % 2 == 1 }.map(\.element))
            Self.show(Self.doubted(whole) { doubtful.contains($0) }, on: &page)
            for key in [ShortcutKey.arrowDown, .arrowDown, .arrowDown, .arrowUp] {
                _ = page.handleKey(KeyInputEvent(key: key))
                let place = try #require(page.contractUnderCursor?.option?.strike)
                #expect(!doubtful.contains(place), "\(place)")
            }
            // Without one that is known there is nothing under the keys.
            Self.show(Self.doubted(whole) { _ in true }, on: &page)
            #expect(page.contractUnderCursor == nil)
        }
    }

    @Test("A template takes strikes that exist, and waits while one that belongs into it is in doubt")
    func templates() async throws {
        try await Self.withPage { page, _ in
            let whole = try #require(page.environment.chains[Self.long.expiryId])
            func chip(_ id: StrategyTemplateId) -> StrategyTemplateChip? { page.builder.templates.first { $0.id == id } }
            #expect(chip(.straddle)?.disabledReason == nil)
            let spot = whole.chain.spot
            Self.show(Self.doubted(whole) { abs($0 - spot) < 3 }, on: &page)
            #expect(chip(.straddle)?.disabledReason == "The strikes around it are still being looked up.")
            // Far away it does not matter.
            Self.show(Self.doubted(whole) { $0 < spot * 0.6 }, on: &page)
            #expect(chip(.straddle)?.disabledReason == nil)
        }
    }

    @Test("The expected move ends at strikes that exist")
    func expectedMove() async throws {
        try await Self.withPage { page, _ in
            let whole = try #require(page.environment.chains[Self.long.expiryId])
            let inside = whole.chain.rows.filter(\.isInsideExpectedMove).map(\.strike)
            let (first, last) = (try #require(inside.first), try #require(inside.last))
            Self.show(Self.doubted(whole) { $0 == first || $0 == last }, on: &page)
            let rows = Self.strikes(page)
            #expect(rows.first(where: \.isFirstInside)?.id == inside[1] && rows.first(where: \.isLastInside)?.id == inside[inside.count - 2])
            #expect(rows.first { $0.id == first }?.isInsideExpectedMove == false)
        }
    }

    @Test("Under delayed prices, without a subscription and after hours the head says so and counts no contract as live")
    func marksInTheHead() async throws {
        try await Self.withPage { page, _ in
            func words() -> [String] { page.header.notices.map(\.text) }
            var environment = page.environment
            environment.strikeLines = StrikeLines(live: 0, wanted: 48, ceiling: 50, refusal: .gatewayError(code: 354, message: "Not subscribed"))
            page.receive(environment)
            #expect(words().count == 1 && !words()[0].contains("live"), "\(words())")
            environment.strikeLines = nil
            environment.now = try #require(TradeDate(yyyymmdd: "20261226")).easternDate(hour: 12, minute: 0)
            page.receive(environment)
            #expect(words() == ["Closed"])
        }
    }
}
