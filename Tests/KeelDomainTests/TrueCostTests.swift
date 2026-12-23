import Foundation
import Testing
@testable import KeelDomain

/// The cases and examples of `design/r13/DILUTED-COST.md`.
@Suite("TrueCostTests")
struct TrueCostTests {
    private let start = TradeDate(year: 2026, month: 6, day: 1)

    /// `quantity price commission`, one trade a day.
    private func trades(_ lines: String...) throws -> [TrueCostTrade] {
        try lines.enumerated().map { place, line in
            let parts = try line.split(separator: " ").map { try #require(Decimal(string: String($0))) }
            return TrueCostTrade(
                day: start.addingCalendarDays(place), signedQuantity: parts[0], amount: -parts[0] * parts[1],
                commission: parts.count > 2 ? -parts[2] : 0
            )
        }
    }

    private func cost(_ trades: [TrueCostTrade], held: Decimal) throws -> TrueCost {
        try #require(TrueCost.outcome(of: trades, held: held).cost)
    }

    private func rounded(_ value: Decimal) -> String { KeelFormat.money(value) }

    @Test("The owner's question: 100 at 100, sold at 150, 100 at 125 cost 75")
    func ownersQuestion() throws {
        let found = try cost(trades("100 100", "-100 150", "100 125"), held: 100)
        #expect(found.perShare == 75)
        #expect(found.closedRounds.count == 1)
        #expect(found.closedNet == 5_000)
        #expect(found.currentRound.net == -12_500)
        #expect(found.currentRound.firstDay == start.addingCalendarDays(2))
    }

    @Test("Below zero after a large gain, and after a part was sold")
    func belowZero() throws {
        #expect(try cost(trades("100 100", "-100 250", "100 125"), held: 100).perShare == -25)
        let part = try cost(trades("100 100", "-50 250"), held: 50)
        #expect(part.perShare == -50)
        #expect(part.closedRounds.isEmpty)
        #expect(part.currentRound.sold.averagePrice == 250)
    }

    @Test("Short: gains raise it, losses lower it, and it can fall below zero")
    func short() throws {
        let gained = try cost(trades("-100 50", "100 40", "-100 60"), held: -100)
        #expect(gained.perShare == 70)
        #expect(gained.closedRounds.first?.isLong == false)
        #expect(gained.closedNet == 1_000)
        #expect(try cost(trades("-100 50", "100 70", "-100 60"), held: -100).perShare == 40)
        #expect(try cost(trades("-100 50", "100 150", "-100 60"), held: -100).perShare == -40)
    }

    @Test("A trade that closes and turns the position belongs to two rounds, its commission by shares")
    func turning() throws {
        let found = try cost(trades("100 100 1.00", "-150 120 1.50"), held: -50)
        #expect(rounded(found.perShare) == "159.95")
        #expect(found.closedRounds.count == 1)
        #expect(found.closedNet == 1_998)
        #expect(found.closedRounds.first?.sold.quantity == 100)
        #expect(found.currentRound.isLong == false)
        #expect(found.currentRound.net == Decimal(string: "5999.5"))
        #expect(found.currentRound.firstDay == found.closedRounds.first?.lastDay)

        let back = try cost(trades("-100 100", "250 90"), held: 150)
        #expect(back.currentRound.isLong)
        #expect(rounded(back.perShare) == "83.33")
    }

    @Test("What a turning trade is divided into adds up to it exactly")
    func turningIsExact() throws {
        let found = try cost(trades("3 10 0.35", "-10 11.37 1.01"), held: -7)
        let whole = try #require(Decimal(string: "82.34"))  // -30 - 0.35 + 113.70 - 1.01
        #expect(found.closedNet + found.currentRound.net == whole)
    }

    @Test("Fractions of a share are compared exactly")
    func fractions() throws {
        let held = try #require(Decimal(string: "1.2345"))
        #expect(rounded(try cost(trades("1 100", "0.2345 110"), held: held).perShare) == "101.90")
        let more = try #require(Decimal(string: "10.0371"))
        #expect(try cost(trades("10 100", "0.0371 100"), held: more).perShare == 100)
        #expect(TrueCost.outcome(of: try trades("10 100", "0.0371 100"), held: 10) == .mismatch(sum: more, held: 10))
        // Many small ones: no rounding on the way, neither from no shares to no shares.
        let small = try trades("0.1 10", "0.2 10", "-0.3 11", "0.7 10")
        #expect(try cost(small, held: Decimal(string: "0.7")!).closedRounds.count == 1)
    }

    @Test("Trades that do not add up to the shares held give no number")
    func mismatch() throws {
        #expect(TrueCost.outcome(of: try trades("100 100"), held: 1_000) == .mismatch(sum: 100, held: 1_000))
        #expect(TrueCost.outcome(of: [], held: 100) == .mismatch(sum: 0, held: 100))
        #expect(TrueCost.outcome(of: try trades("100 100", "-100 110"), held: 100) == .mismatch(sum: 0, held: 100))
        #expect(TrueCost.outcome(of: try trades("100 100"), held: -100) == .mismatch(sum: 100, held: -100))
    }

    @Test("A split while shares are held gives no number, one between two rounds does no harm")
    func splits() throws {
        #expect(TrueCost.outcome(of: try trades("100 400"), held: 400) == .mismatch(sum: 100, held: 400))
        #expect(try cost(trades("100 400", "-100 440", "400 100"), held: 400).perShare == 90)
    }

    @Test("Many rounds stay apart, in their order")
    func manyRounds() throws {
        let lines = (1...7).flatMap { ["10 \(100 + $0)", "-10 \(102 + $0)"] } + ["10 100"]
        let all = try lines.enumerated().map { place, line in
            let trade = try #require(try trades(line).first)
            return TrueCostTrade(day: start.addingCalendarDays(place), signedQuantity: trade.signedQuantity, amount: trade.amount)
        }
        let found = try cost(all, held: 10)
        #expect(found.closedRounds.count == 7)
        #expect(found.closedRounds.allSatisfy { $0.net == 20 })
        #expect(found.closedRounds.map(\.firstDay) == found.closedRounds.map(\.firstDay).sorted())
        #expect(found.perShare == 86)
    }

    @Test("A fill counts with the number IB wrote, and without a commission until it comes")
    func fills() throws {
        let account = AccountNumber(written: "DU0000000"), stock = try Contract(symbol: "NVDA", kind: .stock)
        let time = start.easternDate(minuteOfDay: 600)
        func fill(_ commission: Double?) throws -> TrueCostTrade {
            TrueCostTrade(try OrderExecution(
                execId: "1", orderId: 1, accountId: account, contract: stock, side: .sell, quantity: 3, price: 180.1,
                venue: "", timestamp: time, commission: commission
            ))
        }
        #expect(try fill(nil).amount == Decimal(string: "540.3"))
        #expect(try fill(nil).commission == 0)
        #expect(try fill(1.07).commission == Decimal(string: "-1.07"))
        #expect(try fill(1.07).signedQuantity == -3)
        #expect(try fill(1.07).day == start)
    }
}
