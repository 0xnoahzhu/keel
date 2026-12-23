import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage

/// What `A22` found where the broker ends and Keel begins: the account, the menu, the memory on disk, and the waiting.
@Suite("A22: the boundary is shut")
@MainActor
struct BoundaryIsShutTests {
    private struct Desk {
        let store: KeelStore
        let broker: OtherMarketBroker
        let clock: TestClock
        let root: URL

        func close() async {
            await broker.setMode(.normal)
            await store.shutdown()
            try? FileManager.default.removeItem(at: root)
        }
    }

    private func open(
        mode: OtherMarketBroker.Mode = .normal,
        root: URL? = nil,
        list: [String] = ["ZZTA"]
    ) async throws -> Desk {
        let clock = TestClock(now: OtherMarketBroker.referenceNow)
        let broker = OtherMarketBroker(clock: clock, mode: mode)
        let (store, folder) = try await KeelStore.makeIsolated(broker: broker, clock: clock, rootDirectory: root)
        try await store.start()
        for symbol in list {
            _ = try await store.watchlistStore.addSymbol(symbol, toListId: WatchlistSet.defaultSelectedId)
        }
        await store.refreshT16UndoAndWatchlists()
        await store.selectWatchlist(id: WatchlistSet.defaultSelectedId)
        if mode != .silent { await store.market.settled() }
        return Desk(store: store, broker: broker, clock: clock, root: folder)
    }

    /// Lets tasks run without moving the clock.
    private func turns() async {
        for _ in 0..<200 { await Task.yield() }
    }

    @Test("the record of fills belongs to the account that the broker reports")
    func accountOfTheLedger() async throws {
        let desk = try await open()
        #expect(desk.store.orderLedger.accountId == OtherMarketBroker.accountId)
        await desk.close()
    }

    @Test("the menu Simulate exists with a broker that plays a market, and only with it, locked or not")
    func menuSimulate() async throws {
        let desk = try await open()
        #expect(!CommandRouter.menus(for: desk.store.commandMenuState()).contains { $0.id == .simulate })
        _ = await desk.store.dispatchCommand(.lock)
        #expect(desk.store.isLocked)
        #expect(!CommandRouter.menus(for: desk.store.commandMenuState()).contains { $0.id == .simulate })
        await desk.close()

        let (sample, root) = try await KeelStore.makeInMemoryTestStore()
        #expect(CommandRouter.menus(for: sample.commandMenuState()).contains { $0.id == .simulate })
        try? FileManager.default.removeItem(at: root)
    }

    @Test("a damaged file of known contracts is replaced by the next answer of the broker, and read again at the next start")
    func damagedContracts() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a22-damaged")
        let disk = try DiskStore(rootDirectory: root)
        try FileManager.default.createDirectory(
            at: disk.contractsCacheFileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data("{ \"records\": [ {".utf8).write(to: disk.contractsCacheFileURL)

        let desk = try await open(root: root, list: ["KLYR"])
        await desk.store.waitForPendingWrites()
        let held = try await disk.allCachedContracts()
        #expect(held.contains { $0.contract.symbol == "KLYR" && $0.contract.name == "Klyra Optical Holdings" })
        await desk.broker.setMode(.normal)
        await desk.store.shutdown()

        // The name is known at once, although this broker says nothing.
        let next = try await open(mode: .silent, root: root, list: [])
        #expect(next.store.companyName(forSymbol: "KLYR") == "Klyra Optical Holdings")
        await next.close()
    }

    @Test("a replay asks for the past of the rows in sight, and of others when they come into sight")
    func replayInSight() async throws {
        let desk = try await open(list: ["ZZTA", "QRNX", "VLTX", "KLYR", "BRMX", "MVRK"])
        let store = desk.store
        await store.navigate(to: .trade)
        store.setListRowsInSight(["ZZTA", "KLYR"])
        #expect(store.enterReplay(dayOffset: -1, relativeMinuteET: 700))
        #expect(pastSymbols(store).isSuperset(of: ["ZZTA", "KLYR"]))
        // VLTX has a working order, QRNX is held: their prices are on screen as well.
        #expect(pastSymbols(store).isDisjoint(with: ["BRMX", "MVRK"]))

        store.setListRowsInSight(["BRMX", "MVRK"])
        #expect(pastSymbols(store).isSuperset(of: ["ZZTA", "BRMX", "MVRK"]))
        #expect(!pastSymbols(store).contains("KLYR"))
        await desk.close()
    }

    private func pastSymbols(_ store: KeelStore) -> Set<String> {
        Set(store.market.needs(for: .past).compactMap { need in
            switch need {
            case .bars(let key, _): return key.contract.symbol
            default: return nil
            }
        })
    }

    @Test("Close… opens its review after three seconds when the broker says nothing, and a late answer still arrives")
    func closingReviewDoesNotWait() async throws {
        let desk = try await open(mode: .silent)
        let position = try #require(desk.store.livePositions.first)
        var isOpen = false
        let opening = Task { isOpen = await desk.store.openClosingReview(contractId: position.contract.id) }
        await turns()
        #expect(!isOpen)
        // Once for the price of the review, once for what arrives while it is open.
        for _ in 0..<2 {
            desk.clock.advance(by: KeelStore.longestWaitForFacts)
            await turns()
        }
        await opening.value
        #expect(isOpen)
        #expect(desk.store.overlays.sheet?.id == "review")
        #expect(desk.store.trading.facts[position.contract.id] == nil)

        // The broker speaks again: what was asked fails, and the next question is answered.
        await desk.broker.setMode(.normal)
        await turns()
        await desk.store.loadFacts(for: position.contract)
        #expect(desk.store.trading.facts[position.contract.id] != nil)
        await desk.close()
    }

    @Test("a new alert suggests no price before there is one, and suggests it once the quote is there")
    func alertWithoutPrice() async throws {
        let desk = try await open(mode: .silent)
        let window = try #require(AlertWindowViewModel(request: .symbol("ZZTA"), store: desk.store))
        let loading = Task { await window.loadHistory() }
        await turns()
        #expect(number(window)?.text == "")
        #expect(!window.canSave)
        #expect(window.sentenceText.contains(KeelFormat.emDash))
        window.typeText("8.00", in: .value)
        #expect(window.canSave)

        await desk.broker.setMode(.normal)
        await desk.broker.stepTick()
        await desk.store.flushBrokerEvents()
        await loading.value
        // What the person typed stays; the kinds beside it have their numbers.
        #expect(number(window)?.text == "8.00")
        window.chooseKind(.fallsBelow)
        let suggested = try #require(number(window).flatMap { Double($0.text) })
        #expect(suggested > 6.5 && suggested < 7.34, "a little below the price of 7.34")
        window.close()
        await desk.close()
    }

    private func number(_ window: AlertWindowViewModel) -> AlertNumberToken? {
        window.sentence.lazy.compactMap { part in
            if case .number(let token) = part { return token }
            return nil
        }.first
    }
}
