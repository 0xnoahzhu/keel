import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain
@testable import KeelStorage

/// The files that hold data of accounts, and the files of before the accounts had data of their own (`PLAN.md` A49).
@Suite("Files of the accounts (A49)")
struct AccountFilesTests {
    private static let first: AccountNumber = "DU0000000"
    private static let second: AccountNumber = "U0000001"

    private let clock = TestClock()

    private static func encoder() -> JSONEncoder { DiskStore.makeJSONEncoder(prettyPrinted: false) }

    private func withDisk(_ body: (DiskStore) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a49")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(try DiskStore(rootDirectory: root, clock: clock))
    }

    private func notice(_ id: String, _ kind: NotificationKind) -> NotificationItem {
        NotificationItem(id: id, timestamp: clock.now, kind: kind, title: id, body: "")
    }

    private func rule(_ id: String, onPosition: Bool) throws -> AlertRule {
        let contract = try Contract.stock("NVDA")
        let position = try Position(contract: contract, quantity: 10, averagePrice: 100, marketPrice: 110)
        return try AlertRule(
            id: id, subject: onPosition ? .stockPosition(position) : .symbol(contract),
            condition: AlertCondition(kind: onPosition ? .positionPnLAbove : .risesAbove, parameters: [.value: .number(500)])
        )
    }

    private func write(_ text: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url)
    }

    // MARK: - Notices

    @Test("Notices of an older file: those about orders wait for the first account that connects, the others are everyone's from the start", arguments: [true, false])
    func olderNotices(_ isPlainList: Bool) async throws {
        try await withDisk { disk in
            let items = [notice("fill", .fill), notice("price", .priceAlert), notice("gateway", .connection)]
            if isPlainList {
                try write(Self.encoder().encode(items), to: disk.notificationsFileURL)
            } else {
                // The form of just before: entries without an owner.
                let entries = try items.map { item in
                    ["item": try JSONSerialization.jsonObject(with: Self.encoder().encode(item)), "isHandled": false, "originallyNeededAction": false]
                }
                let envelope: [String: Any] = ["schemaVersion": 1, "retentionDays": 90, "entries": entries]
                try write(JSONSerialization.data(withJSONObject: envelope), to: disk.notificationsFileURL)
            }
            let store = NotificationStore(diskStore: disk)
            #expect(try await Set(store.load(for: nil, asOf: clock.now).map(\.id)) == ["price", "gateway"])
            // An end of the app before any account connected loses nothing.
            try await store.append(notice("later", .system), of: .everyone, asOf: clock.now)
            let again = NotificationStore(diskStore: disk)
            try await again.claim(for: Self.first)
            #expect(try await Set(again.load(for: Self.first, asOf: clock.now).map(\.id)) == ["fill", "price", "gateway", "later"])
            // The next one gets nothing of it, however often it asks.
            try await again.claim(for: Self.second)
            #expect(try await Set(again.load(for: Self.second, asOf: clock.now).map(\.id)) == ["price", "gateway", "later"])
            let third = NotificationStore(diskStore: disk)
            #expect(try await third.load(for: Self.first, asOf: clock.now).count == 4)
        }
    }

    @Test("Two accounts can have a notice of the same name, and a mark or a deletion in one leaves the other alone")
    func sameName() async throws {
        try await withDisk { disk in
            let store = NotificationStore(diskStore: disk)
            for account in [Self.first, Self.second] { try await store.append(notice("order-1", .order), of: .account(account), asOf: clock.now) }
            _ = try await store.markRead(id: "order-1", in: Self.first)
            #expect(try await store.load(for: Self.first, asOf: clock.now).map(\.item.isUnread) == [false])
            #expect(try await store.load(for: Self.second, asOf: clock.now).map(\.item.isUnread) == [true])
        }
    }

    @Test("What a notice warned of is over: that is kept in the file, with the owner, and only for the account it was said of")
    func isOver() async throws {
        try await withDisk { disk in
            let store = NotificationStore(diskStore: disk)
            for account in [Self.first, Self.second] { try await store.append(notice("risk", .optionRisk), of: .account(account), asOf: clock.now) }
            try await store.setOver(["risk": true], in: Self.first)
            let again = NotificationStore(diskStore: disk)
            for (account, isOver) in [(Self.first, true), (Self.second, false)] {
                let entries = try await again.load(for: account, asOf: clock.now)
                #expect(entries.map(\.isOver) == [isOver] && entries.map(\.owner) == [.account(account)])
            }
            try await again.setOver(["risk": false], in: Self.first)
            #expect(try await again.allEntries(for: Self.first).map(\.isOver) == [false])
        }
    }

    // MARK: - Alerts

    @Test("Alerts of an older file: those on a position go to the first account, those on a symbol are watched in every one")
    func olderAlerts() async throws {
        try await withDisk { disk in
            try write(Self.encoder().encode([rule("position", onPosition: true), rule("price", onPosition: false)]), to: disk.alertsFileURL)
            #expect(try await disk.loadAlerts(for: nil)?.map(\.id) == ["price"])
            // Written before any account is known: the alert on the position is still there afterwards.
            try await disk.saveAlerts([rule("price", onPosition: false), rule("price 2", onPosition: false)], for: nil)
            try await disk.claimAlerts(for: Self.first)
            try await disk.claimAlerts(for: Self.second)
            #expect(try await Set(#require(disk.loadAlerts(for: Self.first)).map(\.id)) == ["position", "price", "price 2"])
            #expect(try await Set(#require(disk.loadAlerts(for: Self.second)).map(\.id)) == ["price", "price 2"])
        }
    }

    @Test("Saving the alerts of one account keeps those of the other")
    func alertsOfTwo() async throws {
        try await withDisk { disk in
            try await disk.saveAlerts([rule("mine", onPosition: true), rule("price", onPosition: false)], for: Self.first)
            try await disk.saveAlerts([rule("theirs", onPosition: true)], for: Self.second)
            #expect(try await disk.loadAlerts(for: Self.first)?.map(\.id) == ["mine"], "The price alert was deleted for everybody.")
            #expect(try await disk.loadAlerts(for: Self.second)?.map(\.id) == ["theirs"])
        }
    }

    @Test("A file of alerts that cannot be read for a moment is an error at the save, and the next save keeps the alerts of the other account")
    func alertsUnreadableForAMoment() async throws {
        try await withDisk { disk in
            try await disk.saveAlerts([rule("theirs", onPosition: true)], for: Self.second)
            let aside = disk.alertsFileURL.appendingPathExtension("aside")
            try FileManager.default.moveItem(at: disk.alertsFileURL, to: aside)
            try FileManager.default.createDirectory(at: disk.alertsFileURL, withIntermediateDirectories: false)
            for _ in 0..<2 {
                await #expect(throws: StorageError.self) { try await disk.saveAlerts([rule("mine", onPosition: true)], for: Self.first) }
            }
            try FileManager.default.removeItem(at: disk.alertsFileURL)
            try FileManager.default.moveItem(at: aside, to: disk.alertsFileURL)
            try await disk.saveAlerts([rule("mine", onPosition: true)], for: Self.first)
            #expect(try await disk.loadAlerts(for: Self.first)?.map(\.id) == ["mine"])
            #expect(try await disk.loadAlerts(for: Self.second)?.map(\.id) == ["theirs"])
        }
    }

    // MARK: - The Risk per Trade and the List of Accounts

    @Test("The risk per trade of an older file goes to the first account; the other one has the amount of the start, and each keeps its own")
    func risk() async throws {
        try await withDisk { disk in
            try write(Data(#"{"schemaVersion":1,"defaultRiskPerTradeUSD":750}"#.utf8), to: disk.settingsFileURL)
            let store = SettingsStore(diskStore: disk)
            #expect(try await store.load().riskPerTrade(in: Self.first) == 750)
            try await store.claimRiskPerTrade(for: Self.first)
            try await store.setRiskPerTrade(200, in: Self.second)
            let read = try await SettingsStore(diskStore: disk).load()
            #expect(read.riskPerTrade(in: Self.first) == 750 && read.riskPerTrade(in: Self.second) == 200)
            #expect(read.riskPerTrade(in: "U0000002") == 500 && read.defaultRiskPerTradeUSD == nil)
        }
    }

    @Test("The accounts that were met are remembered for the next start")
    func accounts() async throws {
        try await withDisk { disk in
            #expect(try await disk.loadAccounts().isEmpty)
            let met = [BrokerAccount(number: Self.first, host: "127.0.0.1", port: 1111), BrokerAccount(number: Self.second, host: "10.0.0.7", port: 2222)]
            try await disk.saveAccounts(met)
            #expect(try await disk.loadAccounts() == met)
            #expect(met.map(\.isOnThisMac) == [true, false])
        }
    }
}
