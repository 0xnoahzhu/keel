import Foundation
import KeelDomain
import Testing
@testable import KeelStorage

/// The folder of a Keel that knew only the simulated market is put in order once (`PLAN.md` `H03`).
@Suite("H03: two markets on one disk")
struct MarketFoldersTests {
    private static let moved = ["data/alerts.json", "data/alerts-watched.json", "data/notifications.json", "data/ledger/old/fills.jsonl"]

    private struct Folder {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("keel-markets-\(UUID().uuidString)", isDirectory: true)

        func disk() throws -> DiskStore { try DiskStore(rootDirectory: root, clock: TestClock()) }

        func write(_ text: String, to path: String) throws {
            let place = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: place)
        }

        func text(_ path: String) -> String? { try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) }

        func files() -> Set<String> {
            let base = root.resolvingSymlinksInPath().path(percentEncoded: false)
            let all = FileManager.default.enumerator(at: root.resolvingSymlinksInPath(), includingPropertiesForKeys: [.isRegularFileKey])
            return Set((all?.compactMap { $0 as? URL } ?? []).filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true }
                .map { String($0.resolvingSymlinksInPath().path(percentEncoded: false).dropFirst(base.count)).trimmingCharacters(in: ["/"]) })
        }

        func remove() { try? FileManager.default.removeItem(at: root) }
    }

    /// What a Keel of before has left.
    private static func old() throws -> Folder {
        let folder = Folder()
        for path in moved { try folder.write(content(of: path), to: path) }
        for path in ["data/watchlists.json", "config/settings.json", "config/layout.json", "config/lock/pin.json", "data/history.sqlite"] {
            try folder.write("own \(path)", to: path)
        }
        try folder.write(
            #"{"activeSymbol":"KO","schemaVersion":1,"userSymbols":[{"conId":9001,"isBuiltIn":false,"kind":"stock","name":"Coca-Cola / Co","primaryExchange":"NYSE","symbol":"KO"}]}"#,
            to: "data/lock-symbols.json"
        )
        for path in ["contracts.json", "market-rules.json", "lock-bars.json", "candles.sqlite", "share/old.keel"] {
            try folder.write("invented", to: "caches/\(path)")
        }
        return folder
    }

    private static func content(of path: String) -> String {
        path == "data/alerts.json" ? #"{"alerts":[{"id":"one"}],"schemaVersion":2}"# : "simulated \(path)"
    }

    private static func holdsNoAlert(_ folder: Folder) -> Bool {
        let text = (folder.text("data/alerts.json") ?? "").filter { !$0.isWhitespace }
        return text == #"{"alerts":[],"schemaVersion":3}"#
    }

    private static func expectInOrder(_ folder: Folder) {
        for path in moved {
            // The Gateway's own alerts begin with an empty file, in a version that an older app leaves alone (`A74`).
            if path == "data/alerts.json" { #expect(holdsNoAlert(folder)) } else { #expect(folder.text(path) == nil) }
            #expect(folder.text("simulated/\(path)") == content(of: path))
        }
        for path in ["data/watchlists.json", "config/settings.json", "config/layout.json", "config/lock/pin.json", "data/history.sqlite"] {
            #expect(folder.text(path) == "own \(path)")
        }
        #expect(!folder.files().contains { $0.hasPrefix("caches/") })
        #expect(folder.text("data/lock-symbols.json")?.contains("KO") == true)
        #expect(folder.text("data/lock-symbols.json")?.contains("conId") == false)
        #expect(folder.files().contains("simulated/moved.json"))
    }

    @Test("What the simulated market kept goes to its own place, the caches go, what the person made stays")
    func once() async throws {
        let folder = try Self.old()
        defer { folder.remove() }
        let disk = try folder.disk()
        try await disk.keepMarketsApart()
        Self.expectInOrder(folder)
        let stocks = try await LockSymbolList(diskStore: disk).load()
        #expect(stocks.userSymbols.map(\.symbol) == ["KO"] && stocks.userSymbols.first?.name == "Coca-Cola / Co" && stocks.activeSymbol == "KO")

        // From now on the root belongs to IB Gateway, and nothing is moved or emptied again.
        try folder.write("real", to: "data/alerts.json")
        try folder.write("real", to: "caches/contracts.json")
        try await folder.disk().keepMarketsApart()
        #expect(folder.text("data/alerts.json") == "real" && folder.text("caches/contracts.json") == "real")
        #expect(folder.text("simulated/data/alerts.json") == Self.content(of: "data/alerts.json"))
    }

    @Test("Keel is ended after each step: every file is whole in one place, and the next start goes on", arguments: 0..<DiskStore.moveSteps.count)
    func brokenOff(after steps: Int) async throws {
        let folder = try Self.old()
        defer { folder.remove() }
        #expect(try await folder.disk().keepMarketsApart(stepsAtMost: steps) == false)
        #expect(!folder.files().contains("simulated/moved.json"))
        for path in Self.moved {
            #expect([folder.text(path), folder.text("simulated/\(path)")].compactMap(\.self) == [Self.content(of: path)])
        }
        try await folder.disk().keepMarketsApart()
        Self.expectInOrder(folder)
    }

    @Test("A new folder gets the mark and nothing else")
    func newFolder() async throws {
        let folder = Folder()
        defer { folder.remove() }
        try await folder.disk().keepMarketsApart()
        #expect(folder.files() == ["data/alerts.json", "simulated/moved.json"] && Self.holdsNoAlert(folder))
        #expect(try await folder.disk().shouldTellOfSimulatedAlerts() == false)
    }

    @Test("A name that is taken gets a number, and nothing is overwritten")
    func takenName() async throws {
        let folder = try Self.old()
        defer { folder.remove() }
        try folder.write("first", to: "simulated/data/alerts.json")
        try folder.write("second", to: "simulated/data/alerts 2.json")
        try folder.write("first", to: "simulated/data/ledger/x")
        try await folder.disk().keepMarketsApart()
        #expect(folder.text("simulated/data/alerts.json") == "first" && folder.text("simulated/data/alerts 2.json") == "second")
        #expect(folder.text("simulated/data/alerts 3.json") == Self.content(of: "data/alerts.json"))
        #expect(folder.text("simulated/data/ledger 2/old/fills.jsonl") == "simulated data/ledger/old/fills.jsonl")
    }

    @Test("The disk refuses: nothing is lost, nothing is read or written where it does not belong, and later it goes through")
    func refused() async throws {
        let folder = try Self.old()
        defer { folder.remove() }
        let data = folder.root.appendingPathComponent("data").path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: data)
        let disk = try folder.disk()
        await #expect(throws: StorageError.self) { try await disk.keepMarketsApart() }
        #expect(Self.moved.allSatisfy { folder.text($0) == Self.content(of: $0) })
        #expect(folder.text("caches/contracts.json") == "invented")

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: data)
        #expect(try await disk.loadAlerts(for: nil) == nil)
        await #expect(throws: StorageError.self) { try await disk.saveAlerts([], for: nil) }
        #expect(folder.text("data/alerts.json") == Self.content(of: "data/alerts.json"))
        try await disk.keepMarketsApart()
        Self.expectInOrder(folder)
        try await disk.saveAlerts([], for: nil)
        #expect(folder.text("data/alerts.json") != nil)
    }

    @Test("Reset Keel leaves the place of the simulated market alone")
    func reset() async throws {
        let folder = try Self.old()
        defer { folder.remove() }
        let disk = try folder.disk()
        try await disk.keepMarketsApart()
        let before = folder.files().filter { $0.hasPrefix("simulated/") }
        try await disk.resetConfigurationAndCaches()
        #expect(folder.files().filter { $0.hasPrefix("simulated/") } == before && before.count == 5)
    }

    @Test("The alerts that stay in the simulated market are told of once")
    func toldOnce() async throws {
        let folder = try Self.old()
        defer { folder.remove() }
        let disk = try folder.disk()
        #expect(await disk.shouldTellOfSimulatedAlerts() == false)
        try await disk.keepMarketsApart()
        #expect(await disk.shouldTellOfSimulatedAlerts())
        #expect(await disk.shouldTellOfSimulatedAlerts() == false)
        #expect(try await folder.disk().shouldTellOfSimulatedAlerts() == false)
    }

    @Test("A file without contract numbers, a damaged one and one of a later Keel stay byte for byte", arguments: [
        #"{"activeSymbol":"NVDA", "schemaVersion":1,"userSymbols":[]}"#, "{ damaged",
        #"{"activeSymbol":"KO","schemaVersion":7,"userSymbols":[{"conId":9001,"symbol":"KO"}]}"#
    ])
    func untouched(text: String) async throws {
        let folder = Folder()
        defer { folder.remove() }
        try folder.write(text, to: "data/lock-symbols.json")
        try await folder.disk().keepMarketsApart()
        #expect(folder.text("data/lock-symbols.json") == text)
    }

    @Test("The simulated market writes none of its numbers, and leaves those of IBKR where they are")
    func inventedNumbers() async throws {
        let folder = Folder()
        defer { folder.remove() }
        let disk = try folder.disk()
        let real = LockSymbolList(diskStore: disk)
        _ = try await real.addSymbol("KO", name: "Coca-Cola Co", primaryExchange: "NYSE", kind: .stock, conId: 8894)
        let simulated = LockSymbolList(diskStore: disk, hasInventedNumbers: true)
        _ = try await simulated.addSymbol("PEP", name: "PepsiCo Inc", primaryExchange: "NASDAQ", kind: .stock, conId: 9002)
        let kept = try await LockSymbolList(diskStore: disk).load().userSymbols
        #expect(kept.first { $0.symbol == "KO" }?.conId == 8894)
        #expect(kept.contains { $0.symbol == "PEP" && $0.conId == nil })
    }

    @Test("The stamps for another Mac forget the alerts of the simulated market, and nobody has deleted them")
    func changeBook() async throws {
        let folder = Folder()
        defer { folder.remove() }
        let clock = TestClock(), disk = try DiskStore(rootDirectory: folder.root, clock: clock)
        let first = PersonData(lockStocks: [LockStock(symbol: "SPY", name: "SPY", primaryExchange: "ARCA", isETF: true)])
        await disk.beginChangeBook(first: first, held: first, clock: clock)
        let rule = try AlertRule(id: "one", subject: .symbol(Contract(symbol: "NVDA", kind: .stock)), condition: .priceAbove(1))
        try await disk.saveAlerts([rule], for: nil)
        await disk.note(.lockStocks, PersonData(lockStocks: first.lockStocks + [LockStock(symbol: "KO", name: "KO", primaryExchange: "NYSE", conId: 9001)]))
        let before = try await disk.personState().state
        #expect(before.data.alerts.count == 1 && before.data.lockStocks.map(\.conId) == [nil, 9001])

        let next = try DiskStore(rootDirectory: folder.root, clock: clock)
        try await next.keepMarketsApart()
        await next.beginChangeBook(first: first, held: PersonData(lockStocks: before.data.lockStocks.map(\.withoutContractNumber)), clock: clock)
        let after = try await next.personState().state
        #expect(after == before.withoutAlerts().withoutContractNumbers())
        #expect(after.data.alerts.isEmpty && after.data.lockStocks.map(\.symbol) == ["SPY", "KO"])
        #expect(after.data.lockStocks.allSatisfy { $0.conId == nil })
    }
}
