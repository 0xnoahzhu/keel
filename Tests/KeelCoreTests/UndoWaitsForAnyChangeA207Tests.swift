import Foundation
import Synchronization
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// Holds the disk of a store: whoever wants to write waits, until `goOn`.
/// It keeps a thread while it holds, so only one test at a time may do it.
final class HeldDisk: Sendable {
    private let holds = DispatchSemaphore(value: 0), goes = DispatchSemaphore(value: 0)

    func hold(_ disk: DiskStore) async {
        Task.detached { await disk.stand(self.holds, until: self.goes) }
        await stands()
    }

    func hold(_ database: TradeHistoryStore) async {
        Task.detached { await database.stand(self.holds, until: self.goes) }
        await stands()
    }

    func goOn() { goes.signal() }

    private func stands() async {
        while !isHeld() { try? await Task.sleep(for: .milliseconds(1)) }
    }

    private func isHeld() -> Bool { holds.wait(timeout: .now()) == .success }
}

extension DiskStore {
    fileprivate func stand(_ holds: DispatchSemaphore, until goes: DispatchSemaphore) {
        holds.signal()
        goes.wait()
    }
}

extension TradeHistoryStore {
    fileprivate func stand(_ holds: DispatchSemaphore, until goes: DispatchSemaphore) {
        holds.signal()
        goes.wait()
    }
}

/// IBKR that takes the question for the quote of one symbol and does not answer it before `answer`.
private final class SilentAboutOne: LoggingBroker, Sendable {
    let base: any KeelBroker
    let log = KeelLog.silent
    let clock: any KeelClock
    let symbol: String
    private let state = Mutex<(isAsked: Bool, isAnswered: Bool, waiting: [CheckedContinuation<Void, Never>])>((false, false, []))

    init(_ base: any KeelBroker, about symbol: String, clock: any KeelClock) {
        (self.base, self.symbol, self.clock) = (base, symbol, clock)
    }

    var isAsked: Bool { state.withLock(\.isAsked) }

    func answer() {
        let ready = state.withLock { state in
            state.isAnswered = true
            defer { state.waiting = [] }
            return state.waiting
        }
        for each in ready { each.resume() }
    }

    private func hold(_ contracts: [Contract]) async {
        guard contracts.contains(where: { $0.symbol == symbol }) else { return }
        await withCheckedContinuation { continuation in
            let isAnswered = state.withLock { state in
                state.isAsked = true
                if !state.isAnswered { state.waiting.append(continuation) }
                return state.isAnswered
            }
            if isAnswered { continuation.resume() }
        }
    }

    func subscribeQuotes(_ contracts: [Contract]) async {
        await hold(contracts)
        await base.subscribeQuotes(contracts)
    }

    func subscribeQuotes(_ contracts: [Contract], for role: QuoteReaderRole) async {
        await hold(contracts)
        await base.subscribeQuotes(contracts, for: role)
    }
}

/// A207: what A206 did for alerts, for every other change that Undo can take back, and for Undo itself.
@Suite("A207: Undo right after any other change", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct UndoWaitsForAnyChangeA207Tests {
    enum Change: String, CaseIterable, Sendable {
        case newList, renameList, hideList, deleteList, addSymbol, removeSymbol, moveSymbol, listColumn, listColumnWidth
        case portfolioColumn, strip, theme, setting, lockSymbol, handled, deleteNotification
    }

    private func opened() async throws -> (store: KeelStore, folder: URL) {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a207")
        let clock = TestClock()
        let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: SimulatedBroker(clock: clock), rootDirectory: folder)
        try await store.start()
        await store.market.settled()
        // An Undo reads them too: they are part of what is compared.
        await store.refreshLockSymbols()
        return (store, folder)
    }

    /// The part of a change that comes before its last click, and that click.
    private func prepared(_ change: Change, in store: KeelStore) async throws -> @MainActor () async -> Void {
        let list = try #require(store.watchlists.first { $0.canEditSymbols && $0.canDelete && $0.symbols.count > 1 })
        let other = try #require(store.watchlists.first { $0.id != list.id && $0.canEditSymbols })
        let symbol = try #require(list.symbols.first { !other.symbols.contains($0) } ?? list.symbols.first)
        switch change {
        case .newList: return { _ = await store.startNewWatchlistFlow(initialName: "Another") }
        case .renameList:
            await store.beginManageListsRename(listId: list.id)
            store.updateManageListsRenameText("Renamed")
            return { await store.commitManageListsRename() }
        case .hideList: return { await store.setWatchlistHidden(id: other.id, isHidden: true) }
        case .deleteList:
            await store.requestDeleteWatchlist(id: list.id)
            return { await store.confirmPendingWatchlistDeletion() }
        case .addSymbol:
            let new = try #require(["KO", "PFE", "IWM", "DIA", "F"].first { !list.symbols.contains($0) })
            _ = await store.selectWatchlist(id: list.id)
            return { _ = await store.commitWatchlistAddSymbol(new) }
        case .removeSymbol: return { await store.removeSymbol(symbol, fromWatchlist: list.id) }
        case .moveSymbol: return { await store.moveSymbol(symbol, fromWatchlist: list.id, toWatchlist: other.id) }
        case .listColumn:
            await store.resetWatchlistColumnWidth(.last)
            await store.beginWatchlistColumnResize(column: .last, startX: 100)
            store.updateWatchlistColumnResize(currentX: 90)
            return { await store.endWatchlistColumnResize() }
        case .listColumnWidth:
            await store.beginWatchlistColumnResize(column: .change, startX: 100)
            store.updateWatchlistColumnResize(currentX: 90)
            await store.endWatchlistColumnResize()
            return { await store.resetAllWatchlistColumns() }
        case .portfolioColumn:
            let column = try #require(store.portfolioState.columnLayout.visibleColumns.dropFirst(2).first)
            return { await store.movePortfolioColumn(column, toIndex: 4) }
        case .strip: return { try? await store.setShowMarketStrip(!store.settings.showMarketStrip) }
        case .theme: return { try? await store.setTheme(store.settings.theme == .dark ? .light : .dark) }
        case .setting: return { try? await store.changeSetting(.orderWording(OrderWordingChoice.allCases.first { $0 != store.settings.orderWording }!)) }
        case .lockSymbol:
            let entry = try LockSymbolEntry(contract: .stock("KO", conId: 8_894, name: "Coca-Cola", primaryExchange: "NYSE"))
            try await store.addLockSymbol(entry)
            return { try? await store.removeLockSymbol(entry.symbol) }
        case .handled:
            let id = try #require(store.notificationEntries.first { !$0.isHandled }).id
            return { await store.setNotificationHandled(id: id, true) }
        case .deleteNotification:
            let id = try #require(store.notificationEntries.first).id
            return { await store.deleteNotification(id: id) }
        }
    }

    /// What a person sees of all that can change here.
    private struct Seen: Equatable {
        let lists: [WatchlistSet], arrangement: WatchlistArrangement, columns: PortfolioColumnLayout, settings: KeelSettings
        let lockSymbols: [String]?, handled: [String: Bool]

        @MainActor init(_ store: KeelStore) {
            (lists, arrangement, columns) = (store.watchlists, store.watchlistArrangement, store.portfolioState.columnLayout)
            (settings, lockSymbols) = (store.settings, store.lockSymbols?.userSymbols.map(\.symbol))
            handled = Dictionary(uniqueKeysWithValues: store.notificationEntries.map { ($0.id, $0.isHandled) })
        }
    }

    @Test("⌘Z while it is being written takes back this change, not nothing and not the one before", arguments: Change.allCases)
    func takesBackThisOne(change: Change) async throws {
        let (store, folder) = try await opened()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.changeSetting(.attachBracket(!store.settings.attachBracketByDefault))
        let older = store.settings.attachBracketByDefault
        let act = try await prepared(change, in: store)
        let before = Seen(store), entries = store.undoSnapshot.undoEntries.count
        let disk = HeldDisk()
        await disk.hold(store.diskStore)
        let changing = Task { await act() }
        for _ in 0..<50 { await Task.yield() }
        let undoing = Task { await store.dispatchCommand(.undo) }
        for _ in 0..<50 { await Task.yield() }
        disk.goOn()
        await changing.value
        #expect(await undoing.value)
        #expect(Seen(store) == before)
        #expect(store.settings.attachBracketByDefault == older)
        #expect(store.undoSnapshot.undoEntries.count == entries)
        #expect(await store.dispatchCommand(.redo))
        #expect(Seen(store) != before)
        await store.shutdown()
    }

    @Test("A symbol that was added stands in the list, and ⌘Z takes it back, while IBKR has not answered the question for its quote", arguments: [false, true])
    func quoteNotAnswered(returnCameFirst: Bool) async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a207")
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = TestClock()
        let broker = SilentAboutOne(SimulatedBroker(clock: clock), about: "KO", clock: clock)
        let (store, _) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker, rootDirectory: folder)
        try await store.start()
        await store.market.settled()
        let coke = try Contract.stock("KO", conId: 8_894, name: "Coca-Cola", primaryExchange: "NYSE")
        store.registerT16Contract(coke)
        store.market.registerKnownContracts([coke])
        let list = try #require(store.watchlists.first { $0.canEditSymbols && !$0.symbols.contains("KO") })
        _ = await store.selectWatchlist(id: list.id)
        try await store.changeSetting(.attachBracket(!store.settings.attachBracketByDefault))
        let older = store.settings.attachBracketByDefault
        func symbols() -> [String] { store.watchlists.first { $0.id == list.id }?.symbols ?? [] }
        func waits(until isSo: () -> Bool) async -> Bool {
            for _ in 0..<2_000 where !isSo() { try? await Task.sleep(for: .milliseconds(1)) }
            return isSo()
        }

        let adding = Task { if returnCameFirst { store.addWhenAnswered("KO", to: list.id, chosen: "KO") } else { _ = await store.commitWatchlistAddSymbol("KO") } }
        #expect(await waits { broker.isAsked })
        #expect(symbols() == list.symbols + ["KO"])
        let undoing = Task { await store.dispatchCommand(.undo) }
        #expect(await waits { store.undoSnapshot.canRedo })
        #expect(symbols() == list.symbols)
        #expect(store.settings.attachBracketByDefault == older)
        broker.answer()
        await adding.value
        #expect(await undoing.value)
        await store.market.settled()
        #expect(symbols() == list.symbols)
        #expect(store.settings.attachBracketByDefault == older)
        await store.shutdown()
    }

    @Test("⌘Z twice in a row takes back two changes, and ⇧⌘Z twice brings both again")
    func twice() async throws {
        let (store, folder) = try await opened()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = store.settings.attachBracketByDefault, second = store.settings.showMarketStrip
        try await store.changeSetting(.attachBracket(!first))
        try await store.changeSetting(.showMarketStrip(!second))
        for command in [CommandId.undo, .redo] {
            let disk = HeldDisk()
            await disk.hold(store.diskStore)
            let one = Task { await store.dispatchCommand(command) }
            for _ in 0..<50 { await Task.yield() }
            let two = Task { await store.dispatchCommand(command) }
            for _ in 0..<50 { await Task.yield() }
            disk.goOn()
            #expect(await one.value)
            #expect(await two.value)
            #expect((store.settings.attachBracketByDefault == first) == (command == .undo))
            #expect((store.settings.showMarketStrip == second) == (command == .undo))
            #expect(store.undoSnapshot.undoEntries.count == (command == .undo ? 0 : 2))
            #expect(store.undoSnapshot.redoEntries.count == (command == .undo ? 2 : 0))
        }
        await store.shutdown()
    }
}
