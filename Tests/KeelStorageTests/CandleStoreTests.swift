import Foundation
import KeelDomain
import Testing
@testable import KeelStorage

@Suite("KeelStorage A43 — finished candles on the disk")
struct CandleStoreTests {
    private let clock = TestClock(now: TradeDate(year: 2026, month: 12, day: 11).easternDate(hour: 12, minute: 0, second: 0))

    private func withFile(_ body: (URL) async throws -> Void) async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a43-candles")
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder.appendingPathComponent("caches/candles.sqlite"))
    }

    private func series(_ symbol: String = "NVDA", _ interval: BarInterval = .minute5, extendedHours: Bool = true) throws -> CandleSeriesID {
        CandleSeriesID(contract: try Contract.stock(symbol), interval: interval, extendedHours: extendedHours)
    }

    private func day(_ number: Int, follows: Int? = nil, count: Int = 10, price: Double = 100, interval: BarInterval = .minute5) -> CandleDay {
        let date = TradeDate(year: 2026, month: 12, day: number)
        let start = date.easternDate(hour: 9, minute: 30, second: 0)
        return CandleDay(
            tradeDate: date, follows: follows.map { TradeDate(year: 2026, month: 12, day: $0) },
            bars: (0..<count).map { n in
                let open = price + Double(n) / 100
                return Bar(
                    timestamp: start.addingTimeInterval(Double(n) * 300), open: open, high: open + 0.5, low: open - 0.25, close: open + 0.1,
                    volume: 1_000 + n, vwap: n % 2 == 0 ? open + 0.05 : nil, tradeCount: n % 3 == 0 ? n : nil, interval: interval,
                    session: n < 4 ? "pre" : n < 8 ? "regular" : nil
                )
            }
        )
    }

    @Test("Candles come back as they went in, also from a file that was closed")
    func roundTrip() async throws {
        try await withFile { url in
            let given = [day(1), day(2, follows: 1), day(3, follows: 2)]
            let store = CandleStore(fileURL: url, source: .ibkr, clock: clock)
            try await store.keep(given, of: try series())
            #expect(try await store.days(try series(), count: 1_000) == given)
            await store.close()
            let again = CandleStore(fileURL: url, source: .ibkr, clock: clock)
            #expect(try await again.days(try series(), count: 1_000) == given)
            #expect(try await again.days(try series(), count: 11) == Array(given.suffix(2)), "whole trade dates, and no more than are needed")
            #expect(try await again.days(try series(), endingWith: given[1].tradeDate, count: 1_000) == Array(given.prefix(2)))
            #expect(try await again.days(try series(), endingWith: TradeDate(year: 2026, month: 12, day: 4), count: 5).isEmpty)
        }
    }

    @Test("Contracts, lengths, hours, and the simulated market are apart")
    func seriesAreApart() async throws {
        try await withFile { url in
            let store = CandleStore(fileURL: url, source: .ibkr, clock: clock)
            try await store.keep([day(1)], of: try series())
            for other in [try series("AAPL"), try series("NVDA", .minute15), try series("NVDA", .minute5, extendedHours: false)] {
                #expect(try await store.days(other, count: 10).isEmpty)
            }
            let simulated = CandleStore(fileURL: url, source: .simulated, clock: clock)
            #expect(try await simulated.days(try series(), count: 10).isEmpty)
            #expect(try series("NVDA", .day1) == series("NVDA", .day1, extendedHours: false), "a day is one candle in all hours")
        }
    }

    @Test("Nothing is drawn over a gap: the row of days ends where one is missing, until it is filled")
    func gapEndsTheRow() async throws {
        try await withFile { url in
            let store = CandleStore(fileURL: url, source: .ibkr, clock: clock)
            let id = try series()
            try await store.keep([day(1), day(2, follows: 1)], of: id)
            try await store.keep([day(7), day(8, follows: 7)], of: id)
            #expect(try await store.days(id, count: 1_000).map(\.tradeDate.day) == [7, 8])
            try await store.keep([day(3, follows: 2), day(4, follows: 3), day(7, follows: 4)], of: id)
            #expect(try await store.days(id, count: 1_000).map(\.tradeDate.day) == [1, 2, 3, 4, 7, 8])
            try await store.keep([day(3)], of: id)
            #expect(try await store.days(id, count: 1_000).count == 6, "a later answer that begins with a day does not unlearn the one before")
            try await store.forget([TradeDate(year: 2026, month: 12, day: 4)], of: id)
            #expect(try await store.days(id, count: 1_000).map(\.tradeDate.day) == [7, 8])
        }
    }

    @Test("A row longer than one read of the file is whole")
    func longRow() async throws {
        try await withFile { url in
            let store = CandleStore(fileURL: url, source: .ibkr, clock: clock)
            let first = TradeDate(year: 2026, month: 1, day: 1)
            let days = (0..<200).map { n in
                let date = first.addingCalendarDays(n)
                return CandleDay(
                    tradeDate: date, follows: n > 0 ? first.addingCalendarDays(n - 1) : nil,
                    bars: [Bar(timestamp: date.easternDate(hour: 10, minute: 0, second: 0), open: 1, high: 2, low: 0.5, close: Double(n + 1), volume: n)]
                )
            }
            try await store.keep(days, of: try series())
            #expect(try await store.days(try series(), count: 1_000) == days)
            #expect(try await store.days(try series(), count: 57) == Array(days.suffix(57)))
        }
    }

    @Test("Over the limit, what was not looked at for the longest time goes first")
    func limit() async throws {
        try await withFile { url in
            let store = CandleStore(fileURL: url, source: .ibkr, clock: clock, limit: 400_000)
            for (n, symbol) in ["A", "B", "C"].enumerated() {
                clock.advance(by: .seconds(3_600))
                try await store.keep([day(1 + n, count: 2_000)], of: try series(symbol))
            }
            clock.advance(by: .seconds(3_600))
            #expect(try await store.days(try series("A"), count: 1).count == 1, "A is looked at again")
            clock.advance(by: .seconds(3_600))
            try await store.keep([day(4, count: 2_000)], of: try series("D"))
            var left: [String] = []
            for symbol in ["A", "B", "C", "D"] where try await !store.days(try series(symbol), count: 1).isEmpty { left.append(symbol) }
            #expect(left == ["A", "D"] || left == ["A", "C", "D"])
            #expect(try await store.size() <= 400_000)
        }
    }

    @Test("Candles of an option go thirty days after its last day")
    func expiredOptions() async throws {
        try await withFile { url in
            let option = try Contract.option(underlying: "NVDA", expiry: "20261211", strike: 180, right: .call)
            let id = CandleSeriesID(contract: option, interval: .minute5, extendedHours: false)
            let store = CandleStore(fileURL: url, source: .ibkr, clock: clock)
            try await store.keep([day(10)], of: id)
            clock.advance(by: .seconds(30 * 86_400))
            #expect(try await store.days(id, count: 1).count == 1)
            clock.advance(by: .seconds(2 * 86_400))
            #expect(try await store.days(id, count: 1).isEmpty)
        }
    }

    @Test("A split takes every series of the contract, and Clear takes all and frees the disk")
    func forgetting() async throws {
        try await withFile { url in
            let store = CandleStore(fileURL: url, source: .ibkr, clock: clock)
            for id in [try series(), try series("NVDA", .day1), try series("AAPL")] { try await store.keep([day(1, count: 500)], of: id) }
            try await store.forgetEverything(ofContract: try Contract.stock("NVDA").id)
            #expect(try await store.days(try series(), count: 1).isEmpty)
            #expect(try await store.days(try series("NVDA", .day1), count: 1).isEmpty)
            #expect(try await store.days(try series("AAPL"), count: 1).count == 1)
            #expect(try await store.size() > 0)
            try await store.clear()
            #expect(!FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
            #expect(try await store.size() == 0)
            try await store.keep([day(1)], of: try series())
            #expect(try await store.days(try series(), count: 1).count == 1)
        }
    }

    @Test("A damaged file is begun anew without a file beside it")
    func damagedFile() async throws {
        try await withFile { url in
            let store = CandleStore(fileURL: url, source: .ibkr, clock: clock)
            try await store.keep([day(1)], of: try series())
            await store.wholeFileCheck?.value
            await store.close()
            for end in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: url.path(percentEncoded: false) + end) }
            try Data(repeating: 0x5A, count: 20_000).write(to: url)
            #expect(try await store.days(try series(), count: 1).isEmpty)
            try await store.keep([day(2)], of: try series())
            #expect(try await store.days(try series(), count: 1).map(\.tradeDate.day) == [2])
            let names = try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path(percentEncoded: false))
            #expect(names.allSatisfy { ["candles.sqlite", "candles.sqlite-wal", "candles.sqlite-shm"].contains($0) }, "\(names)")
        }
    }

    @Test("Reset Keel takes the candles with the other caches")
    func reset() async throws {
        let folder = try DiskStore.makeTemporaryRootDirectory(prefix: "keel-a43-reset")
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = try DiskStore(rootDirectory: folder)
        let store = CandleStore(diskStore: disk, source: .ibkr, clock: clock)
        try await store.keep([day(1)], of: try series())
        try await disk.resetConfigurationAndCaches()
        #expect(!FileManager.default.fileExists(atPath: disk.candleDatabaseURL.path(percentEncoded: false)))
        #expect(try await store.days(try series(), count: 1).isEmpty)
    }
}
