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
            // On a Saturday the lines are open and nothing moves.
            environment.strikeLines = StrikeLines(live: 33, wanted: 50, ceiling: 50)
            environment.now = try #require(TradeDate(yyyymmdd: "20261226")).easternDate(hour: 12, minute: 0)
            page.receive(environment)
            #expect(words() == ["Closed"])
        }
    }

    @Test("Closed goes by the hours of these options: some trade from 7:30 AM and until 4:15 PM, others in the regular session only")
    func hoursOfTheseOptions() async throws {
        try await Self.withPage { page, store in
            let day = try #require(TradeDate(yyyymmdd: "20261222"))
            @MainActor func isClosed(_ hour: Int, _ minute: Int, _ environment: OptionChainEnvironment) -> Bool {
                var environment = environment
                environment.now = day.easternDate(hour: hour, minute: minute)
                environment.strikeLines = nil
                page.receive(environment)
                return page.header.notices.map(\.text).contains("Closed")
            }
            /// The page of a chain whose contracts came with these hours, as IBKR writes them.
            @MainActor func environment(_ trading: String, _ liquid: String) throws -> OptionChainEnvironment {
                let whole = try #require(page.environment.chains[Self.long.expiryId])
                let named = try Contract.option(
                    underlying: "NVDA", expiry: Self.long.expiryId, strike: whole.chain.rows[0].strike, right: .call,
                    tradingHours: trading, liquidHours: liquid
                )
                let old = whole.chain
                var rows = old.rows
                rows[0] = OptionChainRow(
                    strike: rows[0].strike, call: rows[0].call, put: rows[0].put, spot: old.spot, expectedMove: old.expectedMove, callContract: named
                )
                store.trading.chains["NVDA"] = [Self.long.expiryId: OptionChainSnapshot(
                    chain: OptionChain(
                        symbol: old.symbol, expiryId: old.expiryId, expiryDate: old.expiryDate, expiryLabel: old.expiryLabel, dte: old.dte,
                        spot: old.spot, impliedVolatility: old.impliedVolatility, ivRank: old.ivRank, expectedMove: old.expectedMove,
                        strikeStep: old.strikeStep, rows: rows
                    ),
                    historicalVolatility: whole.historicalVolatility, feedKind: whole.feedKind, asOfTimestamp: whole.asOfTimestamp
                )]
                return try #require(store.optionChainEnvironment(for: page.environment.underlying))
            }
            // Nothing is said wrongly while nobody has named the hours yet.
            let unnamed = page.environment
            #expect(!unnamed.areHoursNamed && !isClosed(8, 0, unnamed) && isClosed(17, 0, unnamed) && isClosed(6, 0, unnamed))
            let long = try environment("20261222:0730-20261222:0925;20261222:0930-20261222:1615", "20261222:0930-20261222:1600")
            #expect(long.areHoursNamed)
            #expect([(7, 0), (9, 27), (16, 20)].allSatisfy { isClosed($0.0, $0.1, long) })
            #expect([(8, 0), (12, 0), (16, 10)].allSatisfy { !isClosed($0.0, $0.1, long) })
            let regular = try environment("20261222:0930-20261222:1600", "20261222:0930-20261222:1600")
            #expect(isClosed(8, 0, regular) && isClosed(16, 10, regular) && !isClosed(12, 0, regular))
        }
    }

    @Test("A leg has a short name that keeps the day, the strike and the side")
    func shortNames() async throws {
        try await Self.withPage { page, _ in
            let strike = try #require(page.environment.chains[Self.long.expiryId]?.chain.rows.first?.strike)
            let isAdded = page.clickCell(strike: strike, right: .put, side: .buy)
            #expect(isAdded)
            let row = try #require(page.builder.legRows.first)
            #expect(row.shortNameText == "1/15 \(KeelFormat.decimal(strike, decimals: 0)) Put", "\(row.shortNameText)")
            #expect(row.nameText == "Jan 15 \(KeelFormat.decimal(strike, decimals: 0)) Put", "\(row.nameText)")
        }
    }
}
