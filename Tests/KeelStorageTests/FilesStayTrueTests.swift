import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage

/// `A74`, `DISK-4`, `DISK-5` and `DISK-X2`: what older apps must leave alone, what was not kept, and a cache that does not grow for ever.
@Suite("KeelStorage A74 — Files That Stay True")
struct FilesStayTrueTests {
    /// How the app before the two markets reads `alerts.json`: it knows version 2.
    private struct AlertsOfVersion2: Codable, Sendable {
        var schemaVersion = 2
        var alerts: [KeptAlert]
    }

    private static let now = TradeDate(year: 2026, month: 12, day: 23).easternDate(hour: 11, minute: 0)
    private static let account = AccountNumber(written: "DU0000000")

    private func withDisk(_ body: (DiskStore, URL) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a74")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(try DiskStore(rootDirectory: root), root)
    }

    private func rule(_ id: String) throws -> AlertRule {
        try AlertRule(
            id: id, subject: .symbol(Contract.stock("NVDA")), condition: AlertCondition(kind: .risesAbove, parameters: [.value: .number(190)]),
            repeatRule: .onlyOnce, hours: .allSessions, isEnabled: true, createdAt: Self.now
        )
    }

    // MARK: - DISK-4

    @Test("After the move the alerts of the Gateway stand in a file that the older app leaves alone, also when there are none")
    func olderAppLeavesAlertsAlone() async throws {
        try await withDisk { disk, root in
            try await disk.keepMarketsApart()
            for step in ["none", "one"] {
                if step == "one" { try await disk.saveAlerts([try rule("real")], for: Self.account) }
                let bytes = try Data(contentsOf: disk.alertsFileURL)
                let older = try DiskStore(rootDirectory: root)
                _ = try await older.readKept(
                    AlertsOfVersion2.self, at: older.alertsFileURL, defaults: AlertsOfVersion2(alerts: []), newestVersion: 2
                )
                try await older.writeJSON(AlertsOfVersion2(alerts: [KeptAlert(account: nil, rule: try rule("of the sample day"))]), to: older.alertsFileURL)
                #expect(try Data(contentsOf: disk.alertsFileURL) == bytes, "\(step)")
            }
        }
    }

    @Test("A file of version 2 is still read, and a folder that was in order is not given an empty one")
    func version2IsRead() async throws {
        try await withDisk { disk, root in
            try await disk.noteMarketsAreApart()
            try await disk.keepMarketsApart()
            #expect(!FileManager.default.fileExists(atPath: disk.alertsFileURL.path))
            try await disk.writeJSON(AlertsOfVersion2(alerts: [KeptAlert(account: nil, rule: try rule("old"))]), to: disk.alertsFileURL)
            let next = try DiskStore(rootDirectory: root)
            #expect(try await next.loadAlerts(for: Self.account)?.map(\.id) == ["old"])
            try await next.saveAlerts([try rule("old"), try rule("new")], for: Self.account)
            #expect(try await next.loadAlerts(for: Self.account)?.count == 2)
        }
    }

    // MARK: - DISK-5

    @Test("The question about an order that cannot be kept is an error, and the file that could not be read stays as it was")
    func questionThatIsNotKept() async throws {
        try await withDisk { disk, root in
            let file = root.appendingPathComponent("config/unanswered-orders.json")
            let question = OrderQuestion(
                id: "order-7", account: Self.account, sentAt: Self.now,
                message: .order(BrokerOrderRequest(
                    accountId: Self.account, contract: try Contract.stock("NVDA"), side: .buy, orderType: "LMT", quantity: 100, limitPrice: 170
                )),
                draft: nil, told: nil
            )
            try await disk.keepOrderQuestion(question)
            let bytes = try Data(contentsOf: file)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
            let next = try DiskStore(rootDirectory: root)
            #expect(try await next.allOrderQuestions().isEmpty)
            await #expect(throws: StorageError.self) { try await next.keepOrderQuestion(question) }
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            #expect(try Data(contentsOf: file) == bytes)
        }
    }

    // MARK: - DISK-X2

    @Test("Expired options and records that nobody asked for in two months leave the cache of the contracts with the next write")
    func contractCacheDoesNotGrow() async throws {
        try await withDisk { disk, _ in
            let gone = try Contract.option(underlying: "TSLA", expiry: "20261218", strike: 340, right: .put)
            let runs = try Contract.option(underlying: "TSLA", expiry: "20270115", strike: 340, right: .put)
            let long = Self.now.addingTimeInterval(-61 * 86_400), lately = Self.now.addingTimeInterval(-20 * 86_400)
            try await disk.cacheContracts([
                CachedContractRecord(contract: gone, cachedAt: lately), CachedContractRecord(contract: runs, cachedAt: lately),
                CachedContractRecord(contract: try Contract.stock("AMD"), cachedAt: long),
                CachedContractRecord(contract: try Contract.stock("MSFT"), cachedAt: lately),
            ])
            try await disk.cacheContract(try Contract.stock("NVDA"), at: Self.now)
            #expect(Set(try await disk.allCachedContracts().map(\.contract.id)) == [runs.id, "stock:MSFT", "stock:NVDA"])
        }
    }
}
