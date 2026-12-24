import Foundation
import KeelTestSupport
import Testing
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage

/// `A74`, `DISK-8`, `DISK-X1`, `DISK-X2` and `DISK-X3`: what goes along to another Mac, what is still known after a restart, and what
/// is not written for nothing.
@MainActor
@Suite("KeelCore A74 — What Is Written, and What Comes Back")
struct FilesOfTheMarketTests {
    private func hub(at now: Date, in root: URL) async throws -> (hub: MarketHub, broker: OtherMarketBroker, disk: DiskStore) {
        let clock = TestClock(now: now)
        let broker = OtherMarketBroker(clock: clock)
        let disk = try DiskStore(rootDirectory: root)
        try await broker.connect()
        let hub = MarketHub(broker: broker, clock: clock, diskStore: disk)
        await hub.start()
        return (hub, broker, disk)
    }

    /// How many files `disk` has written so far.
    private func writes(_ disk: DiskStore) -> UInt64 {
        let token = disk.beginWriteScope()
        disk.endWriteScope(token)
        return token.id
    }

    @Test("What IB says about trading a symbol is still there after a restart on the same day, without a question")
    func limitsAfterRestart() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a74-hub")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try await hub(at: OtherMarketBroker.referenceNow, in: root)
        await first.broker.setLimits(["Not allowed in this account"], borrowFee: 0.0725, for: "ZZTA")
        first.hub.setNeeds([.facts("ZZTA")], for: .tradeFacts)
        await first.hub.settled()
        let before = try #require(first.hub.facts("ZZTA").value)
        #expect(before.ineligibilityReasons == ["Not allowed in this account"])
        await first.hub.stop()

        let second = try await hub(at: OtherMarketBroker.referenceNow.addingTimeInterval(3_600), in: root)
        second.hub.setNeeds([.facts("ZZTA")], for: .tradeFacts)
        await second.hub.settled()
        let after = try #require(second.hub.facts("ZZTA").value)
        #expect((await second.broker.counts()).contractMetadata == 0)
        #expect(after.ineligibilityReasons == before.ineligibilityReasons && after.borrowFeeRate == 0.0725)
        #expect(after.averageVolume == before.averageVolume && after.week52High == before.week52High && after.beta == before.beta)
        await second.hub.stop()
    }

    @Test("A record of an earlier Keel, without those facts, counts as not asked today")
    func recordOfBefore() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a74-hub")
        defer { try? FileManager.default.removeItem(at: root) }
        try await DiskStore(rootDirectory: root).cacheContract(OtherMarketBroker.contract(for: "ZZTA"), at: OtherMarketBroker.referenceNow)
        let later = try await hub(at: OtherMarketBroker.referenceNow.addingTimeInterval(3_600), in: root)
        later.hub.setNeeds([.facts("ZZTA")], for: .tradeFacts)
        await later.hub.settled()
        #expect((await later.broker.counts()).contractMetadata == 1)
        await later.hub.stop()
    }

    @Test("Ten contracts that are asked for together are written together")
    func contractsWrittenTogether() async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a74-hub")
        defer { try? FileManager.default.removeItem(at: root) }
        let (hub, _, disk) = try await hub(at: OtherMarketBroker.referenceNow, in: root)
        let symbols = ["ZZTA", "QRNX", "VLTX", "KLYR", "BRMX", "ZNTH", "MVRK", "SPX", "NDX", "RUT"]
        let before = writes(disk)
        hub.setNeeds(Set(symbols.map { .facts($0) }), for: .tradeFacts)
        await hub.settled()
        await hub.stop()
        #expect(Set(try await disk.allCachedContracts().map(\.contract.symbol)).isSuperset(of: symbols))
        // The contracts and their price steps, twice at most.
        #expect(writes(disk) - before - 1 <= 4, "\(writes(disk) - before - 1) writes")
    }

    @Test("Opening and closing data lines writes nothing, and the numbers on screen follow")
    func meterOfTheLines() async throws {
        let (store, root) = try await KeelStore.makeInMemoryTestStore()
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        func bytes() -> Data? { try? Data(contentsOf: store.diskStore.settingsFileURL) }
        for _ in 0..<20 { await store.flushBrokerEvents() }
        try await store.setTheme(.dark)
        let before = writes(store.diskStore), settings = bytes()
        for used in 1...100 {
            (store.broker as? SimulatedBroker)?.publishForTests([.dataBudgetUpdated(BrokerDataBudget(marketDataLinesUsed: used, marketDataLinesLimit: 100))])
            await store.flushBrokerEvents()
        }
        #expect(store.dataBudget.marketDataLinesUsed == 100)
        #expect(settings != nil && bytes() == settings && settings.map { !String(decoding: $0, as: UTF8.self).contains("dataBudget") } == true)
        #expect(writes(store.diskStore) - before <= 3)
        await store.shutdown()
    }

    @Test("The interval of the chart and the columns of the chain go along to another Mac, and a file without them changes neither")
    func layoutGoesAlong() async throws {
        let (one, first) = try await KeelStore.makeInMemoryTestStore()
        let (two, second) = try await KeelStore.makeInMemoryTestStore()
        defer { for root in [first, second] { try? FileManager.default.removeItem(at: root) } }
        try await one.start()
        try await two.start()
        var record = one.layoutSettings
        #expect(record.keys.contains { $0.rawValue == "chartInterval" } && record.keys.contains { $0.rawValue == "chainColumns" })
        let columns = OptionChainViewModel.ordered([.gamma, .vega]).map(\.rawValue)
        for setting in record.keys {
            if setting.rawValue == "chartInterval" { record[setting] = .text("1h") }
            if setting.rawValue == "chainColumns" { record[setting] = .texts(columns) }
        }
        _ = try await two.takeLayout(record)
        #expect(two.layoutSettings == record)
        #expect(two.tradeChartState.instance().intervalId == "1h" && Set(two.optionChainColumns.map(\.rawValue)) == Set(columns))
        _ = try await two.takeLayout(one.layoutSettings.filter { !["chartInterval", "chainColumns"].contains($0.key.rawValue) })
        #expect(two.tradeChartState.instance().intervalId == "1h" && Set(two.optionChainColumns.map(\.rawValue)) == Set(columns))
        await one.shutdown()
        await two.shutdown()
    }
}
