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

    // MARK: - A220: Unknown Notice Kind From a Newer Keel

    @Test("A stored notification of an unknown OrderNotice.News kind does not lose the other notifications or its own words")
    func unknownOrderNoticeKindKeepsAllOthers() async throws {
        try await withDisk { disk, _ in
            let store = NotificationStore(diskStore: disk)
            let draft = OrderDraft(contract: try Contract.stock("NVDA"), side: .sell, orderType: "STP", quantity: 70, stopPrice: 170)
            let kept = NotificationItem(
                id: "kept-1", timestamp: Self.now.addingTimeInterval(-60), kind: .fill, symbol: "AAPL",
                title: "Bought 10 AAPL @ 220.00", body: "Filled on NASDAQ.", isUnread: false
            )
            let futureLike = NotificationItem(
                id: "future-1", timestamp: Self.now, kind: .order, symbol: "NVDA",
                title: "NVDA: stops cover 50 of 120", body: "Sell 70 shares of NVDA. Cancelled outside Keel.",
                destination: "orders", actionLabel: "Show in Orders", needsAction: true, isUnread: true,
                order: OrderNotice(.leftWithoutStop, draft)
            )
            _ = try await store.append(kept, of: .account(Self.account), asOf: Self.now)
            _ = try await store.append(futureLike, of: .account(Self.account), asOf: Self.now)

            // Replace `"leftWithoutStop"` on disk with a future kind this build does not know.
            let raw = try String(contentsOf: disk.notificationsFileURL, encoding: .utf8)
            #expect(raw.contains("\"leftWithoutStop\""))
            let rewritten = raw.replacing("\"leftWithoutStop\"", with: "\"unknownFutureKindA999\"")
            try Data(rewritten.utf8).write(to: disk.notificationsFileURL)

            let reloaded = NotificationStore(diskStore: disk)
            let entries = try await reloaded.load(for: Self.account, asOf: Self.now)
            #expect(entries.map(\.id) == ["future-1", "kept-1"], "Neither entry is lost.")
            let unknown = try #require(entries.first { $0.id == "future-1" })
            #expect(unknown.item.title == "NVDA: stops cover 50 of 120")
            #expect(unknown.item.body == "Sell 70 shares of NVDA. Cancelled outside Keel.")
            #expect(unknown.item.order == nil && unknown.activeNeedsAction && unknown.item.isUnread)
            #expect(entries.first { $0.id == "kept-1" }?.item.title == "Bought 10 AAPL @ 220.00")
        }
    }

    // MARK: - A220: Watched Protective Stops on Disk

    @Test("Watched stops: written, read back, broken or unreadable file counts as empty, and two accounts stay apart")
    func watchedStopsStorageAndAccounts() async throws {
        try await withDisk { disk, root in
            let secondAccount = AccountNumber(written: "U0000000")
            let nvda = try Contract.stock("NVDA"), aapl = try Contract.stock("AAPL")
            let stopA = try Order(
                id: "stop-a", orderId: 101, permId: 77_001, accountId: Self.account, contract: nvda,
                side: .sell, orderType: "STP", totalQuantity: 100, auxPrice: 170, tif: .gtc, status: .preSubmitted
            )
            let stopB = try Order(
                id: "stop-b", orderId: 202, permId: 77_002, accountId: secondAccount, contract: aapl,
                side: .sell, orderType: "STP", totalQuantity: 50, auxPrice: 210, tif: .day, status: .preSubmitted
            )
            let watchedA = WatchedStop(account: Self.account, order: stopA, seenAt: Self.now, cancelAsked: true)
            let watchedB = WatchedStop(account: secondAccount, order: stopB, seenAt: Self.now, cancelAsked: false)

            // Empty before first write.
            #expect(try await disk.watchedStops(of: Self.account).isEmpty)

            // Write account A, then write account B: both stay intact and separate.
            try await disk.saveWatchedStops([watchedA], for: Self.account)
            try await disk.saveWatchedStops([watchedB], for: secondAccount)
            let reloaded = try DiskStore(rootDirectory: root)
            #expect(try await reloaded.watchedStops(of: Self.account) == [watchedA])
            #expect(try await reloaded.watchedStops(of: secondAccount) == [watchedB])
            #expect(try await reloaded.allWatchedStops().count == 2)

            // Clearing account B leaves account A untouched.
            try await reloaded.saveWatchedStops([], for: secondAccount)
            #expect(try await reloaded.watchedStops(of: Self.account) == [watchedA])
            #expect(try await reloaded.watchedStops(of: secondAccount).isEmpty)

            // Broken JSON counts as empty without throwing.
            try Data("{not valid json".utf8).write(to: disk.watchedStopsFileURL)
            let broken = try DiskStore(rootDirectory: root)
            #expect(try await broken.watchedStops(of: Self.account).isEmpty)

            // Unreadable file counts as empty without throwing.
            try await broken.saveWatchedStops([watchedA], for: Self.account)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: disk.watchedStopsFileURL.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: disk.watchedStopsFileURL.path) }
            let locked = try DiskStore(rootDirectory: root)
            #expect(try await locked.watchedStops(of: Self.account).isEmpty)
        }
    }

    @Test("WatchedStop.hasRunOut distinguishes DAY, GTD and GTC")
    func watchedStopHasRunOut() throws {
        let nvda = try Contract.stock("NVDA")
        let schedule = nvda.sessionSchedule()
        let dec23Noon = TradeDate(year: 2026, month: 12, day: 23).easternDate(hour: 12, minute: 0)
        let dec23AfterClose = TradeDate(year: 2026, month: 12, day: 23).easternDate(hour: 16, minute: 30)
        let dec24Morning = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 10, minute: 0)

        let dayRth = WatchedStop(
            account: Self.account,
            order: try Order(
                id: "day-rth", orderId: 1, permId: 1, accountId: Self.account, contract: nvda, side: .sell,
                orderType: "STP", totalQuantity: 100, auxPrice: 170, tif: .day, outsideRth: false, status: .preSubmitted
            ),
            seenAt: dec23Noon
        )
        #expect(!dayRth.hasRunOut(at: dec23Noon.addingTimeInterval(600), schedule: schedule))
        #expect(dayRth.hasRunOut(at: dec23AfterClose, schedule: schedule))
        #expect(dayRth.hasRunOut(at: dec24Morning, schedule: schedule))

        let gtd = WatchedStop(
            account: Self.account,
            order: try Order(
                id: "gtd-1", orderId: 2, permId: 2, accountId: Self.account, contract: nvda, side: .sell,
                orderType: "STP", totalQuantity: 100, auxPrice: 170, tif: .gtd, goodTillDate: "20261223", status: .preSubmitted
            ),
            seenAt: dec23Noon
        )
        #expect(!gtd.hasRunOut(at: dec23Noon.addingTimeInterval(600), schedule: schedule))
        #expect(gtd.hasRunOut(at: dec24Morning, schedule: schedule))

        let gtc = WatchedStop(
            account: Self.account,
            order: try Order(
                id: "gtc-1", orderId: 3, permId: 3, accountId: Self.account, contract: nvda, side: .sell,
                orderType: "STP", totalQuantity: 100, auxPrice: 170, tif: .gtc, status: .preSubmitted
            ),
            seenAt: dec23Noon
        )
        #expect(!gtc.hasRunOut(at: dec24Morning.addingTimeInterval(30 * 86_400), schedule: schedule))
    }

    @Test("WatchedStop.hasRunOut handles Friday evening, post-close, weekend, half days and non-trading GTD dates from schedule")
    func watchedStopHasRunOutPostCloseEveningWeekendAndHalfDay() throws {
        let nvda = try Contract.stock("NVDA")
        let schedule = nvda.sessionSchedule()

        func stop(_ id: String, type: String = "STP", tif: TimeInForce = .day, outsideRth: Bool = false, gtd: String? = nil, seenAt: Date) throws -> WatchedStop {
            WatchedStop(
                account: Self.account,
                order: try Order(
                    id: id, orderId: 1, permId: 1, accountId: Self.account, contract: nvda, side: .sell,
                    orderType: type, totalQuantity: 100, limitPrice: type == "STP LMT" ? 169 : nil, auxPrice: 170,
                    tif: tif, goodTillDate: gtd, outsideRth: outsideRth, status: .preSubmitted
                ),
                seenAt: seenAt
            )
        }

        // Friday Dec 4 2026: entered after regular close (5:00 PM), in evening (8:30 PM), or on Saturday noon -> good for Monday Dec 7.
        let friAfterClose = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 17, minute: 0)
        let friEvening = TradeDate(year: 2026, month: 12, day: 4).easternDate(hour: 20, minute: 30)
        let satNoon = TradeDate(year: 2026, month: 12, day: 5).easternDate(hour: 12, minute: 0)
        let mon10AM = TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 10, minute: 0)
        let mon5PM = TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 17, minute: 0)
        let mon805PM = TradeDate(year: 2026, month: 12, day: 7).easternDate(hour: 20, minute: 5)
        let tue10AM = TradeDate(year: 2026, month: 12, day: 8).easternDate(hour: 10, minute: 0)

        for seen in [friAfterClose, friEvening, satNoon] {
            let dayStop = try stop("fri-reg", seenAt: seen)
            #expect(!dayStop.hasRunOut(at: mon10AM, schedule: schedule), "Still in its time on Monday morning.")
            #expect(dayStop.hasRunOut(at: mon5PM, schedule: schedule), "Over after Monday regular close.")
            #expect(dayStop.hasRunOut(at: tue10AM, schedule: schedule), "Over on Tuesday.")
        }

        let extFriEvening = try stop("fri-ext", type: "STP LMT", outsideRth: true, seenAt: friEvening)
        #expect(!extFriEvening.hasRunOut(at: mon10AM, schedule: schedule))
        #expect(!extFriEvening.hasRunOut(at: mon5PM, schedule: schedule))
        #expect(extFriEvening.hasRunOut(at: mon805PM, schedule: schedule))

        // Half day: Thursday Dec 24 2026 (Regular closes 1:00 PM ET, Extended closes 5:00 PM ET; Friday Dec 25 is a holiday).
        let dec24Morning = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 11, minute: 0)
        let dec24BeforeHalfClose = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 12, minute: 55)
        let dec24AfterHalfClose = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 13, minute: 5)
        let dec24BeforeExtClose = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 16, minute: 55)
        let dec24AfterExtClose = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 17, minute: 5)
        let dec24Afternoon = TradeDate(year: 2026, month: 12, day: 24).easternDate(hour: 14, minute: 0)
        let monDec28Morning = TradeDate(year: 2026, month: 12, day: 28).easternDate(hour: 10, minute: 0)
        let tueDec29Morning = TradeDate(year: 2026, month: 12, day: 29).easternDate(hour: 10, minute: 0)

        let halfDayReg = try stop("half-reg", seenAt: dec24Morning)
        #expect(!halfDayReg.hasRunOut(at: dec24BeforeHalfClose, schedule: schedule))
        #expect(halfDayReg.hasRunOut(at: dec24AfterHalfClose, schedule: schedule))

        let halfDayExt = try stop("half-ext", type: "STP LMT", outsideRth: true, seenAt: dec24Morning)
        #expect(!halfDayExt.hasRunOut(at: dec24BeforeExtClose, schedule: schedule))
        #expect(halfDayExt.hasRunOut(at: dec24AfterExtClose, schedule: schedule))

        // Entered after half-day regular close -> next trading day is Monday Dec 28 (skipping Dec 25 holiday and weekend).
        let afterHalfClose = try stop("after-half", seenAt: dec24Afternoon)
        #expect(!afterHalfClose.hasRunOut(at: monDec28Morning, schedule: schedule))
        #expect(afterHalfClose.hasRunOut(at: tueDec29Morning, schedule: schedule))

        // GTD date on a non-trading day (Saturday Dec 26) uses the next trading day (Monday Dec 28).
        let weekendGtd = try stop("weekend-gtd", tif: .gtd, gtd: "20261226", seenAt: dec24Morning)
        #expect(!weekendGtd.hasRunOut(at: monDec28Morning, schedule: schedule))
        #expect(weekendGtd.hasRunOut(at: tueDec29Morning, schedule: schedule))
    }
}
