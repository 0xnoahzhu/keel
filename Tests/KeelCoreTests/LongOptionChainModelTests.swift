import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// The page of an expiry with 165 strikes: its rows, its marks, its templates and what its head says.
@Suite("G02: an option chain with every strike, as the page shows it")
@MainActor
struct LongOptionChainModelTests {
    private static let long = LongExpiry.nvidia

    private static func withPage(
        _ symbol: String = "NVDA", _ body: @MainActor (KeelStore, OptionChainViewModel) async throws -> Void
    ) async throws {
        let clock = TestClock()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(
            clock: clock, broker: SimulatedBroker(clock: clock, longExpiry: long)
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let contract = try #require(CanonicalMarket.contract(for: symbol))
        _ = await store.loadOptionExpirations(for: contract)
        _ = await store.loadOptionChain(for: contract, expiryId: long.expiryId)
        var page = OptionChainViewModel(environment: try #require(store.optionChainEnvironment(for: contract)))
        _ = page.chooseExpiry(long.expiryId)
        #expect(page.expiryId == long.expiryId)
        try await body(store, page)
        await store.shutdown()
    }

    private static func strikes(_ page: OptionChainViewModel) -> [OptionStrikeRow] {
        page.rows(width: 1_000).compactMap { if case .strike(let row) = $0 { row } else { nil } }
    }

    @Test("One line of the page says how many contracts are live and why, and only when some are not")
    func linesOfTheStrikes() async throws {
        try await Self.withPage { _, page in
            var page = page
            func words() -> [String] { page.header.notices.map(\.text) }
            var environment = page.environment
            environment.strikeLines = StrikeLines(live: 24, wanted: 48, ceiling: 50)
            page.receive(environment)
            #expect(words() == ["24 of 48 contracts live"])
            #expect(page.header.noticeHelps["24 of 48 contracts live"]?.contains("50") == true)
            environment.strikeLines = StrikeLines(live: 48, wanted: 48, ceiling: 50)
            page.receive(environment)
            #expect(words() == [])
        }
    }

    @Test("While the strikes of another expiry are on their way the expiries stay in use, and the keys go on from the one just chosen")
    func keysWhileLoading() async throws {
        try await Self.withPage { _, page in
            var page = page
            var environment = page.environment
            environment.chains = [:]
            page.receive(environment)
            page.setFocused(true)
            let expiries = environment.expirations.map(\.id)
            _ = page.chooseExpiry(expiries[0])
            #expect(page.showsExpiries && page.isWaitingForStrikes && page.phase != .chain)
            for next in expiries.dropFirst().prefix(3) {
                _ = page.handleKey(KeyInputEvent(key: .arrowRight))
                #expect(page.expiryId == next)
            }
            _ = page.handleKey(KeyInputEvent(key: .arrowLeft))
            #expect(page.expiryId == expiries[2])
        }
    }

    @Test("The contract under the cursor is one act in the log, however often the page is drawn, and a refused one too")
    func chainContractInTheLog() async throws {
        let clock = TestClock()
        let root = FileManager.default.temporaryDirectory.appending(path: "keel-a97-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = LogWriter(rootDirectory: root, about: LogAbout(version: "1", commit: "test", system: "macOS", language: "en"), macClock: clock)
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock, logWriter: writer)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let contracts = try [180.0, 185].map { try Contract.option(underlying: "NVDA", expiry: "20270115", strike: $0, right: .call) }
        for contract in contracts { for _ in 0..<5 { store.previewChainContract(contract) } }
        writer.writeWhatWaits()
        #expect(LogReader(rootDirectory: root).lines(kind: .do, event: "preview-chain-contract").count == 2)
        await store.shutdown()
        writer.end(why: "test")
    }

    // MARK: Rows

    @Test("A row for every strike, and the marks of the expected move, of what is held and of what is ordered on their strikes")
    func rowsAndMarks() async throws {
        try await Self.withPage { _, page in
            let rows = Self.strikes(page)
            #expect(rows.map(\.id) == Self.long.strikes.map(Double.init))
            let chain = try #require(page.chain)
            let inside = rows.filter(\.isInsideExpectedMove).map(\.id)
            #expect(inside.first == (chain.spot - chain.expectedMove).rounded(.up))
            #expect(inside.last == (chain.spot + chain.expectedMove).rounded(.down))
            #expect(inside.count > 40, "The expected move reaches further than the strikes with quotes.")
            #expect(rows.filter(\.isFirstInside).map(\.id) == inside.first.map { [$0] })
            #expect(rows.filter(\.isLastInside).map(\.id) == inside.last.map { [$0] })
            #expect(rows.filter { !$0.tags.isEmpty }.map(\.id) == [Self.long.orderedStrike, Self.long.heldStrike])
            #expect(rows.first { $0.id == Self.long.heldStrike }?.tags.map(\.text) == ["+3C"])
            #expect(rows.first { $0.id == Self.long.orderedStrike }?.tags.map(\.text) == ["W"])
        }
    }

    @Test("Without a quote a cell is a dash; what is held far away has figures")
    func emptyCells() async throws {
        try await Self.withPage { _, page in
            let rows = Self.strikes(page)
            let empty = try #require(rows.first { $0.id == 250 })
            #expect((empty.calls + empty.puts).allSatisfy { $0.text == KeelFormat.emDash })
            let held = try #require(rows.first { $0.id == Self.long.heldStrike })
            #expect(held.calls.first { $0.id == .ask }?.text != KeelFormat.emDash)
            #expect(held.puts.allSatisfy { $0.text == KeelFormat.emDash })
        }
    }

    @Test("The rows know a strike by its place, with the line of the price between them")
    func places() {
        let empty = OptionChainRows()
        #expect(empty.isEmpty && empty.spotIndex == nil && empty.index(ofStrike: 5) == nil)
        let spot = OptionSpotRow(priceText: "", buyTitle: "", sellTitle: "", legText: nil)
        for place in 0...3 {
            let rows = OptionChainRows(strikes: [10, 20, 30], spotPlace: place, spot: spot) { @Sendable index in
                OptionStrikeRow(
                    id: Double(index), strikeText: "", tags: [], isAtTheMoney: false, isInsideExpectedMove: false,
                    isFirstInside: false, isLastInside: false, help: nil, calls: [], puts: []
                )
            }
            #expect(rows.count == 4 && rows.spotIndex == place && rows.strike(at: place) == nil)
            #expect(rows.indices.compactMap { rows.strike(at: $0) } == [10, 20, 30])
            for strike in [10.0, 20, 30] {
                let index = rows.index(ofStrike: strike)
                #expect(index.flatMap { rows.strike(at: $0) } == strike)
            }
            #expect(rows.compactMap { if case .strike(let row) = $0 { row.id } else { nil } } == [0, 1, 2])
            #expect(rows.index(ofStrike: 15) == nil)
        }
    }

    // MARK: Strategies

    @Test("An iron condor stands at the edges of the expected move, says which leg has no quote, and is not sent before it has one")
    func ironCondor() async throws {
        try await Self.withPage { _, page in
            var page = page
            let note = page.builder.apply(.ironCondor)
            #expect(note != nil)
            let chain = try #require(page.chain)
            let legs = page.builder.legs.compactMap { leg in leg.strike.map { ($0, leg.quantity) } }.sorted { $0.0 < $1.0 }
            let below = (chain.spot - chain.expectedMove).rounded(), above = (chain.spot + chain.expectedMove).rounded()
            #expect(legs.map(\.0) == [below - 2, below, above, above + 2])
            #expect(legs.map(\.1) == [1, -1, -1, 1])
            #expect(page.builder.net.problem?.hasPrefix("No quote for ") == true)
            #expect(page.builder.reviewDisabledReason?.hasPrefix("No quote for ") == true)
            #expect(page.builder.reviewSubject == nil)
        }
    }

    // MARK: Head

    @Test("Option volume: both numbers, today alone, the average alone, none; each says what it is")
    func volume() throws {
        var environment = try OptionsFixture.environment()
        func header() -> OptionChainHeader { OptionChainViewModel(environment: environment).header }
        #expect(header().volumeText == nil && header().volumeHelp == nil)
        environment.optionVolumeAverage = 140_000
        #expect(header().volumeText == nil && header().volumeHelp == nil)
        environment.optionVolumeToday = 182_000
        #expect(header().volumeText == "Options volume today 182K \u{00B7} avg 140K")
        #expect(header().volumeHelp == "Option volume of NVDA today and its average, from IB")
        environment.optionVolumeAverage = nil
        #expect(header().volumeText == "Options volume today 182K")
        #expect(header().volumeHelp == "Option volume of NVDA today, from IB")
    }

    @Test("What the figures of the head mean, in both languages and without the names of messages")
    func help() throws {
        let header = OptionChainViewModel(environment: try OptionsFixture.environment()).header
        #expect(header.impliedVolatilityHelp == "Implied volatility of the at-the-money options (IB model)")
        #expect(header.rankHelp
            == "IV rank: where today’s IV sits in its 52-week range (0 to 100), computed by Keel from IB’s daily IV history")
        #expect(header.expectedMoveHelp == "Expected move by Dec 11 2026: \u{00B1}1 standard deviation from the IV (IB model)")
        #expect(header.greeksHelp == "Greeks and implied volatility come from IB’s option model")
        var environment = try OptionsFixture.environment(language: .simplifiedChinese)
        environment.optionVolumeToday = 1_000
        environment.optionVolumeAverage = 1_000
        let chinese = OptionChainViewModel(environment: environment).header
        let texts = [chinese.impliedVolatilityHelp, chinese.rankHelp, chinese.expectedMoveHelp, chinese.volumeHelp, chinese.greeksHelp]
        for text in texts.map({ $0 ?? "" }) {
            #expect(text.contains { $0 > "\u{4E00}" } && !text.contains("tick") && !text.contains("options.help"))
        }
    }

    @Test("The simulated market sends the option volume of the prototype, and it grows; an index has none")
    func simulatedVolume() async throws {
        let clock = TestClock()
        let (store, folder) = try await KeelStore.makeInMemoryTestStore(clock: clock)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.start()
        let nvidia = try #require(CanonicalMarket.contract(for: "NVDA"))
        store.syncOptionChainNeeds(symbol: "NVDA")
        await store.market.settled()
        let first = store.chainEnvironment(for: nvidia)
        #expect(first.optionVolumeToday == 182_000)
        #expect(first.optionVolumeAverage == 140_000)
        await store.stepSimulatedTick(count: 20)
        // The market hub listens to the broker by itself: the store may be through with the ticks before it.
        for _ in 0..<2_000 where store.chainEnvironment(for: nvidia).optionVolumeToday == 182_000 {
            try await Task.sleep(for: .milliseconds(1))
        }
        #expect((store.chainEnvironment(for: nvidia).optionVolumeToday ?? 0) > 182_000)
        #expect(store.chainEnvironment(for: nvidia).optionVolumeAverage == 140_000)

        store.syncOptionChainNeeds(symbol: "SPX")
        await store.market.settled()
        let index = store.chainEnvironment(for: try #require(CanonicalMarket.contract(for: "SPX")))
        #expect(index.quote?.last != nil && index.optionVolumeToday == nil && index.optionVolumeAverage == nil)
        #expect(OptionChainViewModel(environment: index).header.volumeText == nil)
        await store.shutdown()
    }
}
