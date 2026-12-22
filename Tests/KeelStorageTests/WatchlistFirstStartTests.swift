import Foundation
import KeelDomain
import KeelStorage
import Testing

extension WatchlistSet {
    /// Seven lists to test with: three automatic ones and four of the user's, which share some symbols.
    static let sevenTestLists: [WatchlistSet] = {
        let mine = ["NVDA", "AAPL", "MSFT", "AMZN", "META", "TSLA", "AMD", "SPY", "QQQ"]
        let macro = ["SPY", "QQQ", "IWM", "AAPL", "AMZN", "META"]
        let semis = ["NVDA", "AMD", "AVGO", "TSM"]
        let held = ["NVDA", "AAPL", "MSFT", "AMD", "META", "TSLA", "SPY"]
        return [
            WatchlistSet(id: "all", name: "All", symbols: mine + semis + macro + held, isAutomatic: true),
            WatchlistSet(id: "held", name: "Held", symbols: held, isAutomatic: true),
            WatchlistSet(id: "mine", name: "Mine", symbols: mine),
            WatchlistSet(id: "macro", name: "Macro", symbols: macro),
            WatchlistSet(id: "semis", name: "Semis", symbols: semis),
            WatchlistSet(id: "etfs", name: "Index ETFs", symbols: ["SPY", "QQQ", "IWM"]),
            WatchlistSet(id: "alerts", name: "With alerts", symbols: ["NVDA", "AAPL", "TSLA"], isAutomatic: true)
        ]
    }()
}

@Suite("A18: the lists of a first start")
struct WatchlistFirstStartTests {
    @Test("without anything saved there is one empty list called Mine, beside the automatic ones")
    func firstStartHasOneEmptyList() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a18-first")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = WatchlistStore(diskStore: try DiskStore(rootDirectory: root))
        let first = try await store.load()
        #expect(first.lists.filter { !$0.isAutomatic }.map(\.name) == ["Mine"])
        #expect(first.lists.flatMap(\.symbols).isEmpty)
        #expect(first.selectedListId == "mine")

        // What is held and what has an alert fills the automatic lists, not the user's own.
        let filled = try await store.lists(heldSymbols: ["ZZTA"], activeAlertSymbols: ["QRNX"])
        #expect(filled.first { $0.id == "held" }?.symbols == ["ZZTA"])
        #expect(filled.first { $0.id == "alerts" }?.symbols == ["QRNX"])
        #expect(filled.first { $0.id == "mine" }?.symbols == [])

        // The user's own change is what the next start finds, whatever first lists it is given.
        _ = try await store.addSymbol("ZZTA", toListId: "mine")
        let next = WatchlistStore(diskStore: try DiskStore(rootDirectory: root), firstLists: WatchlistSet.sevenTestLists)
        #expect(try await next.load().lists.first { $0.id == "mine" }?.symbols == ["ZZTA"])
    }
}
