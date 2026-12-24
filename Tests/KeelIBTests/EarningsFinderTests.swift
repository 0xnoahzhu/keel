import Foundation
@testable import KeelIB
import Testing

/// A92: the halving behind the earnings date, on answers made up here. `WhatIBKRSendsTests` runs it over the mock gateway.
@Suite("A92: the day of the earnings is found by halving", .timeLimit(.minutes(1)))
struct EarningsFinderTests {
    /// A market of stocks by day, all inside the band unless `width` says otherwise. `own` is the day of the stock looked for.
    private func finder(own: Int?, others: [Int] = [], needs: Double = 0) -> EarningsFinder {
        EarningsFinder { range, width in
            let rows = (others.map { ($0, false) } + (own.map { [($0, true)] } ?? [])).filter { range.contains($0.0) && ($0.1 ? width >= needs : width > 0.02) }
                .sorted { $0.0 < $1.0 }.prefix(50)
            if rows.contains(where: \.1) { return .named }
            return rows.count >= 50 ? .cutOff : .absent
        }
    }

    @Test("Every day of the four months is found, and a stock without a date gives none", arguments: Array(0..<120))
    func everyDay(day: Int) async throws {
        var finder = finder(own: day)
        #expect(try await finder.day() == day)
        #expect(finder.scans <= 9, "\(finder.scans) scans")
    }

    @Test("Nothing within four months, or beyond them, is no date after two scans")
    func none() async throws {
        for own in [nil, 120, 200] {
            var finder = finder(own: own)
            #expect(try await finder.day() == nil)
            #expect(finder.scans == 2)
        }
    }

    @Test("More than fifty stocks before it do not hide the stock: the band gets narrower")
    func crowded() async throws {
        var finder = finder(own: 90, others: (0..<300).map { $0 % 80 })
        #expect(try await finder.day() == 90)
    }

    @Test("A stock whose price has moved is looked for in a wider band")
    func moved() async throws {
        var finder = finder(own: 33, needs: 0.08)
        #expect(try await finder.day() == 33)
    }

    @Test("A stock outside the narrower band is looked for in the crowded one, and is not called absent")
    func movedInACrowd() async throws {
        var finder = finder(own: 90, others: (0..<60).map { $0 % 80 }, needs: 0.02)
        #expect(try await finder.day() == 90)
        #expect(finder.scans <= EarningsFinder.mostScans)
    }

    @Test("When even the narrowest band is crowded, both halves are looked at; a crowd too large gives no date", arguments: [120, 400])
    func crowdedAnyway(crowd: Int) async throws {
        let others = (0..<crowd).map { $0 % 100 }
        var finder = EarningsFinder { range, _ in
            let rows = (others.map { ($0, false) } + [(70, true)]).filter { range.contains($0.0) }.sorted { $0.0 < $1.0 }.prefix(50)
            return rows.contains(where: \.1) ? .named : rows.count >= 50 ? .cutOff : .absent
        }
        if crowd > 200 {
            await #expect(throws: EarningsFinder.Failure.self) { _ = try await finder.day() }
        } else {
            #expect(try await finder.day() == 70)
        }
        #expect(finder.scans <= EarningsFinder.mostScans)
    }

    @Test("A stock that leaves the band during the search gives no date instead of a wrong one")
    func contradiction() async throws {
        var finder = EarningsFinder { range, _ in range.count == EarningsFinder.horizon ? .named : .absent }
        await #expect(throws: EarningsFinder.Failure.self) { _ = try await finder.day() }
    }
}
