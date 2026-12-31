import Foundation
import KeelTestSupport
import KeelDomain
import Testing
@testable import KeelStorage

@Suite("KeelStorage A41 — the history of trades")
struct TradeHistoryStoreTests {
    private typealias Row = StatementWriter.Row

    /// December 23, 2026, 12:00 in New York.
    private let clock = TestClock(now: TradeDate(year: 2026, month: 12, day: 23).easternDate(hour: 12, minute: 0))
    private let account: AccountNumber = "DU0000000"

    private func withStore(_ body: (TradeHistoryStore, DiskStore) async throws -> Void) async throws {
        let root = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a41-history")
        defer { try? FileManager.default.removeItem(at: root) }
        let disk = try DiskStore(rootDirectory: root, clock: clock)
        try await body(TradeHistoryStore(diskStore: disk, clock: clock), disk)
    }

    private func statement(
        _ rows: [Row], period: String = "January 1, 2026 - December 22, 2026", generated: String? = "2026-12-23, 01:25:23 EST",
        account: String = "DU0000000", stocks: [(symbol: String, conId: String)] = [("NVDA", "4815747"), ("AAPL", "265598")]
    ) throws -> ActivityStatement {
        try ActivityStatementReader.read(StatementWriter(account: account, period: period, generated: generated, rows: rows, stocks: stocks).data)
    }

    private func row(
        _ time: String, _ quantity: String = "10", _ price: String = "10", symbol: String = "NVDA", commission: String = "-1",
        profit: String = "0", code: String = "O"
    ) -> Row {
        Row(symbol: symbol, time: time, quantity: quantity, price: price, commission: commission, profit: profit, code: code)
    }

    private let march = "2026-03-10, 10:00:00"
    private let april = "2026-04-10, 10:00:00"
    private let may = "2026-05-11, 10:00:00"
    private let firstHalf = "January 1, 2026 - June 30, 2026"
    private let secondQuarter = "April 1, 2026 - September 30, 2026"

    // MARK: - Once

    @Test("What the reader gave comes back whole, newest first")
    func roundTrip() async throws {
        try await withStore { store, _ in
            let read = try ActivityStatementReader.read(StatementWriter(
                rows: [
                    row(march, "1,200", "184.1234", code: "O;P"), row(march, "1,200", "184.1234", code: "O;P"),
                    row(may, "-0.0371", "190", commission: "0.02", profit: "0.21792186", code: "C"),
                    .option("BRK B 20NOV26 450.5 P", april, "-2", "5.5"),
                    .option("BRK B 20NOV26 450.5 P", "2026-11-20, 16:20:00", "2", "0", profit: "1099.35", code: "C;Ep")
                ],
                stocks: [("NVDA", "4815747"), ("BRK B", "72063691")],
                options: [["BRK B 20NOV26 450.5 P", "777", "BRK B", "100", "2026-11-20", "P", "450.5"]]
            ).data)
            let summary = try await store.importStatement(read)
            #expect(summary == StatementImportSummary(new: 5))
            let kept = try await store.trades(account: account)
            #expect(Set(kept) == Set(read.trades))
            #expect(kept.map(\.time) == kept.map(\.time).sorted(by: >))
            #expect(kept.first?.optionEnd == .expired)
            // The file itself holds it, not the memory of the store.
            await store.close()
            #expect(try await store.trades(account: account) == kept)
        }
    }

    @Test("The same file again adds nothing, and two alike stay two")
    func sameFileAgain() async throws {
        try await withStore { store, _ in
            let read = try statement([row(march), row(march), row(april)])
            #expect(try await store.importStatement(read).new == 3)
            for _ in 1...2 { #expect(try await store.importStatement(read) == StatementImportSummary(alreadyThere: 3)) }
            #expect(try await store.trades(account: account).map(\.number) == [1, 1, 2])
            #expect(try await store.statements(account: account).count == 1)
        }
    }

    @Test("Overlapping files, in either order: every trade once, both in the list", arguments: [false, true])
    func overlap(isReversed: Bool) async throws {
        try await withStore { store, _ in
            let first = try statement([row(march), row(april)], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT")
            let second = try statement([row(april), row(may), row(may)], period: secondQuarter, generated: "2026-10-01, 01:00:00 EDT")
            let order = isReversed ? [second, first] : [first, second]
            let one = try await store.importStatement(order[0])
            let two = try await store.importStatement(order[1])
            #expect(one.new + two.new == 4)
            #expect(two.alreadyThere == 1)
            #expect(try await store.trades(account: account).count == 4)
            let list = try await store.statements(account: account)
            #expect(list.map(\.period) == [second.period, first.period])
            #expect(list.map(\.tradeCount) == [3, 4])
        }
    }

    @Test("The later statement gives commission, profit and codes, whichever comes in first", arguments: [false, true])
    func laterWins(isReversed: Bool) async throws {
        try await withStore { store, _ in
            let early = try statement([row(march, "-10", commission: "-1", profit: "5", code: "C")], generated: "2026-12-23, 01:00:00 EST")
            let late = try statement([row(march, "-10", commission: "-0.9", profit: "5.1", code: "C;P")], generated: "2026-12-24, 01:00:00 EST")
            _ = try await store.importStatement(isReversed ? late : early)
            let summary = try await store.importStatement(isReversed ? early : late)
            #expect(summary == (isReversed ? StatementImportSummary(alreadyThere: 1) : StatementImportSummary(changed: 1)))
            let trade = try #require(try await store.trades(account: account).first)
            #expect(trade.commission == Decimal(string: "-0.9"))
            #expect(trade.realizedProfit == Decimal(string: "5.1"))
            #expect(trade.codes == ["C", "P"])
        }
    }

    @Test("A trade that a later file lacks stays")
    func nothingIsMissing() async throws {
        try await withStore { store, _ in
            _ = try await store.importStatement(try statement([row(march), row(april)], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT"))
            let summary = try await store.importStatement(try statement([row(april)]))
            #expect(summary == StatementImportSummary(alreadyThere: 1))
            #expect(try await store.trades(account: account).count == 2)
        }
    }

    @Test("A renamed share is one share in both files")
    func renamed() async throws {
        try await withStore { store, _ in
            let old = try statement([row(march, symbol: "OLD"), row(may, symbol: "OLD")], period: firstHalf,
                                    generated: "2026-07-01, 01:00:00 EDT", stocks: [("OLD", "99")])
            _ = try await store.importStatement(old)
            // One statement knows the number, the other only both names.
            let new = try statement([row(may, symbol: "NEW")], stocks: [("OLD, NEW", "")])
            #expect(try await store.importStatement(new) == StatementImportSummary(alreadyThere: 1))
            #expect(try await store.trades(account: account).map(\.contract.symbol) == ["NEW", "OLD"])
            _ = try await store.importStatement(try statement([row(march, symbol: "NEW")], generated: "2026-12-24, 01:00:00 EST", stocks: [("NEW", "99")]))
            #expect(try await store.trades(account: account).count == 2)
        }
    }

    // MARK: - Cancelled

    @Test("A line with Ca takes the trade out, in either order, and it does not come back", arguments: [false, true])
    func cancelled(isReversed: Bool) async throws {
        try await withStore { store, _ in
            let first = try statement([row(march), row(april)], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT")
            let second = try statement([row(march, "-10", code: "Ca"), row(may)], period: secondQuarter, generated: "2026-10-01, 01:00:00 EDT")
            let order = isReversed ? [second, first] : [first, second]
            _ = try await store.importStatement(order[0])
            let summary = try await store.importStatement(order[1])
            #expect(summary.takenOut == (isReversed ? 0 : 1))
            #expect(summary.new == 1)
            #expect(try await store.trades(account: account).map(\.tradeDate.month) == [5, 4])
            for again in [first, second] {
                let summary = try await store.importStatement(again)
                #expect(summary.new == 0 && summary.takenOut == 0)
            }
            #expect(try await store.trades(account: account).count == 2)
        }
    }

    @Test("The corrected trade takes the place of the cancelled one")
    func corrected() async throws {
        try await withStore { store, _ in
            let wrong = try statement([row(march)], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT")
            _ = try await store.importStatement(wrong)
            // Another price is another trade.
            let right = try statement([row(march), row(march, "-10", code: "Ca"), row(march, "10", "10.5", code: "O;Co")])
            let summary = try await store.importStatement(right)
            #expect(summary == StatementImportSummary(new: 1, takenOut: 1))
            #expect(try await store.trades(account: account).map(\.price) == [Decimal(string: "10.5")])
            _ = try await store.importStatement(wrong)
            #expect(try await store.trades(account: account).count == 1)

            // The same price: only the commission was wrong.
            _ = try await store.importStatement(try statement([row(april)], period: firstHalf, generated: "2026-07-02, 01:00:00 EDT"))
            _ = try await store.importStatement(try statement(
                [row(april, "-10", code: "Ca"), row(april, commission: "-3", code: "O;Co")], generated: "2026-12-24, 01:00:00 EST"
            ))
            let trades = try await store.trades(account: account)
            #expect(trades.count == 2)
            #expect(trades.first?.commission == -3)
        }
    }

    @Test("One of two alike is cancelled")
    func oneOfTwo() async throws {
        try await withStore { store, _ in
            let both = try statement([row(march), row(march)], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT")
            _ = try await store.importStatement(both)
            let summary = try await store.importStatement(try statement([row(march, "-10", code: "Ca")], period: secondQuarter))
            #expect(summary.takenOut == 1)
            _ = try await store.importStatement(both)
            #expect(try await store.trades(account: account).map(\.number) == [1])
        }
    }

    // MARK: - Accounts

    @Test("Two accounts never mix")
    func accounts() async throws {
        try await withStore { store, _ in
            _ = try await store.importStatement(try statement([row(march)]))
            let other = try await store.importStatement(try statement([row(march), row(march, "-10", code: "Ca"), row(april)], account: "DU0000001"))
            #expect(other.new == 1 && other.takenOut == 0)
            #expect(try await store.trades(account: account).map(\.tradeDate.month) == [3])
            #expect(try await store.trades(account: "DU0000001").map(\.tradeDate.month) == [4])
            #expect(try await store.trades(account: "DU0000001", symbol: "NVDA").count == 1)
            #expect(try await store.trades(account: "DU0000002").isEmpty)
            let own = try #require(try await store.statements(account: account).first)
            #expect(try await store.removeStatement(id: own.id, account: "DU0000001") == nil)
            try await store.removeEverything(account: "DU0000001")
            #expect(try await store.trades(account: "DU0000001").isEmpty)
            #expect(try await store.statements(account: "DU0000001").isEmpty)
            #expect(try await store.trades(account: account).count == 1)
        }
    }

    // MARK: - One symbol

    @Test("The trades of one share with its options, under each of its names")
    func oneSymbol() async throws {
        try await withStore { store, _ in
            _ = try await store.importStatement(try statement([row(march, symbol: "OLD")], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT",
                                                              stocks: [("OLD", "99")]))
            _ = try await store.importStatement(try statement([
                row(may, symbol: "NEW"), row(april, symbol: "BRK B"), .option("BRK B 20NOV26 450 P", may, "1", "2"), row(april, symbol: "NEWS")
            ], stocks: [("OLD, NEW", "99"), ("BRK B", "7"), ("NEWS", "8")]))
            #expect(try await store.trades(account: account, symbol: "new").count == 2)
            #expect(try await store.trades(account: account, symbol: "OLD").count == 2)
            #expect(try await store.trades(account: account, symbol: "BRK.B").count == 2)
            #expect(try await store.trades(account: account, symbol: "NE").isEmpty)
            #expect(try await store.trades(account: account, symbol: "|").isEmpty)
            #expect(try await store.trades(account: account, symbol: " ").isEmpty)
        }
    }

    // MARK: - The list of statements

    @Test("A later statement takes the place of those it covers, whichever comes first", arguments: [false, true])
    func covered(isReversed: Bool) async throws {
        try await withStore { store, _ in
            let part = try statement([row(march), row(april)], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT")
            let year = try statement([row(april), row(may)])
            for one in isReversed ? [year, part] : [part, year] { _ = try await store.importStatement(one) }
            #expect(try await store.trades(account: account).count == 3)
            let list = try await store.statements(account: account)
            #expect(list.map(\.period) == [year.period])
            #expect(list.first?.tradeCount == 3)
            // The trades of the older one belong to it now.
            _ = try await store.removeStatement(id: try #require(list.first).id, account: account)
            #expect(try await store.trades(account: account).isEmpty)
            #expect(try await store.statements(account: account).isEmpty)
        }
    }

    @Test("The same year downloaded again and again does not make the file grow")
    func noGrowth() async throws {
        try await withStore { store, disk in
            for day in 10...20 {
                let summary = try await store.importStatement(try statement(
                    [row(march), row(april, "-10", code: "Ca"), row(may)], period: "January 1, 2026 - December \(day), 2026",
                    generated: "2026-12-\(day + 1), 01:00:00 EST"
                ))
                #expect(summary == (day == 10 ? StatementImportSummary(new: 2) : StatementImportSummary(alreadyThere: 2)))
            }
            await store.close()
            // Version 4 since kept fills of `A247`.
            let file = SQLiteDatabase(url: disk.historyDatabaseURL, migrations: ["", "", "", ""], clock: clock)
            let counts = try file.use { connection in
                try ["statement", "line"].map { table in try connection.first("SELECT count(*) FROM \(table)") { $0.integer(0) } }
            }
            #expect(counts == [1, 3])
        }
    }

    @Test("A wider statement that was made earlier covers nothing")
    func widerButEarlier() async throws {
        try await withStore { store, _ in
            _ = try await store.importStatement(try statement([row(march)], period: firstHalf, generated: "2026-12-24, 01:00:00 EST"))
            _ = try await store.importStatement(try statement([row(march), row(may)]))
            #expect(try await store.statements(account: account).count == 2)
            #expect(try await store.trades(account: account).count == 2)
        }
    }

    @Test("Removing a statement keeps what another one has, gives back what it had cancelled, and can be undone")
    func removal() async throws {
        try await withStore { store, _ in
            _ = try await store.importStatement(try statement([row(march), row(april), row(april)], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT"))
            _ = try await store.importStatement(try statement(
                [row(march, "-10", code: "Ca"), row(april, commission: "-2"), row(april), row(may)], period: secondQuarter,
                generated: "2026-10-01, 01:00:00 EDT"
            ))
            let (trades, list) = (try await store.trades(account: account), try await store.statements(account: account))
            #expect(trades.map(\.tradeDate.month) == [5, 4, 4])
            let removed = try #require(try await store.removeStatement(id: list[0].id, account: account))
            #expect(removed.account == account)
            #expect(try await store.trades(account: account).map(\.tradeDate.month) == [4, 4, 3])
            #expect(try await store.trades(account: account).allSatisfy { $0.commission == -1 })
            #expect(try await store.statements(account: account).map(\.period) == [list[1].period])
            try await store.restore(removed)
            #expect(try await store.trades(account: account) == trades)
            #expect(try await store.statements(account: account).map(\.period) == list.map(\.period))
            #expect(try await store.statements(account: account).map(\.importedAt) == list.map(\.importedAt))
        }
    }

    @Test("The days that no statement covers, without weekends and holidays")
    func missingDays() async throws {
        try await withStore { store, _ in
            func day(_ month: Int, _ day: Int) -> TradeDate { TradeDate(year: 2026, month: month, day: day) }
            #expect(try await store.missingDays(account: account).isEmpty)
            _ = try await store.importStatement(try statement([], period: "November 2, 2026 - November 6, 2026", generated: "2026-11-10, 01:00:00 EST"))
            // Monday follows Friday: no gap.
            _ = try await store.importStatement(try statement([], period: "November 9, 2026 - November 24, 2026", generated: "2026-11-26, 01:00:00 EST"))
            // The 26th is Thanksgiving.
            _ = try await store.importStatement(try statement([], period: "November 27, 2026 - December 4, 2026", generated: "2026-12-06, 01:00:00 EST"))
            #expect(try await store.missingDays(account: account) == [day(11, 25)...day(11, 25), day(12, 7)...day(12, 22)])
            // Made while the 21st was running: that day is not complete in it.
            _ = try await store.importStatement(try statement([], period: "December 7, 2026 - December 21, 2026", generated: "2026-12-21, 15:00:00 EST"))
            #expect(try await store.missingDays(account: account) == [day(11, 25)...day(11, 25), day(12, 21)...day(12, 22)])
            _ = try await store.importStatement(try statement([]))
            #expect(try await store.missingDays(account: account).isEmpty)
            #expect(try await store.missingDays(account: "DU0000001").isEmpty)
        }
    }

    // MARK: - The file

    @Test("Two imports at the same time, through one store and through two")
    func atTheSameTime() async throws {
        try await withStore { store, disk in
            let first = try statement([row(march), row(april)], period: firstHalf, generated: "2026-07-01, 01:00:00 EDT")
            let second = try statement([row(april), row(may)], period: secondQuarter, generated: "2026-10-01, 01:00:00 EDT")
            let other = TradeHistoryStore(diskStore: disk, clock: clock)
            async let one = store.importStatement(first)
            async let two = store.importStatement(second)
            async let three = other.importStatement(first)
            async let four = other.importStatement(second)
            let new = try await [one, two, three, four].map(\.new).reduce(0, +)
            #expect(new == 3)
            #expect(try await store.trades(account: account).count == 3)
            #expect(try await other.trades(account: account).count == 3)
        }
    }

    @Test("A damaged history is put aside, and the import goes into a new one")
    func damaged() async throws {
        try await withStore { store, disk in
            try FileManager.default.createDirectory(at: disk.dataDirectory, withIntermediateDirectories: true)
            try Data(repeating: 7, count: 5_000).write(to: disk.historyDatabaseURL)
            #expect(try await store.importStatement(try statement([row(march)])).new == 1)
            #expect(try await store.trades(account: account).count == 1)
            let notices = await store.takeKeptFileNotices()
            #expect(notices.map(\.fileName) == ["history.sqlite"])
        }
    }

    @Test("Reset Keel removes the history, also under an open store, and leaves the lists")
    func reset() async throws {
        try await withStore { store, disk in
            _ = try await store.importStatement(try statement([row(march)]))
            try await disk.writeJSON(["kept"], to: disk.watchlistsFileURL)
            try await disk.resetConfigurationAndCaches()
            let left = try FileManager.default.contentsOfDirectory(atPath: disk.dataDirectory.path(percentEncoded: false))
            #expect(left == ["watchlists.json"])
            #expect(try await store.trades(account: account).isEmpty)
            #expect(try await store.importStatement(try statement([row(march)])).new == 1)
        }
    }

    @Test("5,000 trades are read and stored in less than a second, and again")
    func speed() async throws {
        let day = TradeDate(year: 2026, month: 1, day: 2)
        let rows = (0..<5_000).map { number -> Row in
            let date = day.addingCalendarDays(number / 14).isoDateString
            let time = String(format: "%@, %02d:%02d:%02d", date, 10 + number % 6, number % 60, number % 59)
            return number % 4 == 0
                ? .option("NVDA 18DEC26 \(100 + number % 80) C", time, "\(number % 9 + 1)", "2.35")
                : row(time, "\(number % 700 + 1)", "184.\(1_000 + number)", symbol: number % 2 == 0 ? "NVDA" : "AAPL")
        }
        let file = StatementWriter(rows: rows).data
        // The best of forty tries: a computer that is busy with something else makes some of them slow, slow code makes all of them slow.
        var first = Duration.seconds(60), again = Duration.seconds(60)
        for number in 0..<40 where max(first, again) >= .seconds(1) {
            if number > 0 { try await Task.sleep(for: .milliseconds(250)) }  // the others get their turn, and this gets a quieter moment
            try await withStore { store, _ in
                for isFirst in [true, false] {
                    let begin = ContinuousClock.now
                    let summary = try await store.importStatement(try ActivityStatementReader.read(file))
                    let time = ContinuousClock.now - begin
                    #expect(isFirst ? summary.new == 5_000 : summary.alreadyThere == 5_000)
                    if isFirst { first = min(first, time) } else { again = min(again, time) }
                }
            }
        }
        #expect(max(first, again) < .seconds(1), "first: \(first), again: \(again)")
        print("A41 speed, first: \(first), again: \(again)")
    }
}
