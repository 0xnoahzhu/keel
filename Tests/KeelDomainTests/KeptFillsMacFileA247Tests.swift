import Foundation
import Testing
@testable import KeelDomain

/// Kept fills domain model, `TradeSums.joined`, and `MacFile` round-trip and validation (`A247` P1, P3, P4, P8).
@Suite("KeelDomain A247: kept fills, joining, and MacFile")
struct KeptFillsMacFileA247Tests {
    private let paper = AccountNumber(written: "DU0000000")
    private let live = AccountNumber(written: "U0000000")

    private func day(_ y: Int, _ m: Int, _ d: Int) -> TradeDate { TradeDate(year: y, month: m, day: d) }

    private func stockFill(
        account: AccountNumber? = nil,
        execId: String = "0000e1a7.67501234.01.01",
        orderId: Int = 101,
        symbol: String = "NVDA",
        conId: Int? = 4_815_747,
        day: TradeDate? = nil,
        hour: Int = 10,
        minute: Int = 15,
        second: Int = 0,
        signedQuantity: Decimal = 5,
        price: Decimal = 115,
        commission: Decimal? = -1,
        realizedProfit: Decimal? = nil
    ) -> KeptFill {
        let d = day ?? self.day(2026, 12, 30)
        return KeptFill(
            account: account ?? paper,
            execId: execId,
            orderId: orderId,
            contract: RecordedContract(symbol: symbol, conId: conId),
            time: d.easternDate(hour: hour, minute: minute, second: second),
            tradeDate: d,
            signedQuantity: signedQuantity,
            price: price,
            commission: commission,
            realizedProfit: realizedProfit
        )
    }

    @Test("fillIdentity parses revision suffixes and keeps plain ids intact")
    func fillIdentityParsing() {
        #expect(OrderExecution.fillIdentity(of: "0000e1a7.67501234.01.01") == ("0000e1a7.67501234.01", 1))
        #expect(OrderExecution.fillIdentity(of: "0000E1A7.67501234.01.02") == ("0000e1a7.67501234.01", 2))
        #expect(OrderExecution.fillIdentity(of: "0000e1a7.67501234.01.12") == ("0000e1a7.67501234.01", 12))
        #expect(OrderExecution.fillIdentity(of: "plain-exec") == ("plain-exec", 0))
    }

    @Test("KeptFill.joined is commutative, associative and idempotent: later revision wins, then known commission")
    func joiningRules() {
        let rev1NoComm = stockFill(execId: "0000e1a7.67501234.01.01", price: 115, commission: nil)
        let rev1WithComm = stockFill(execId: "0000e1a7.67501234.01.01", price: 115, commission: Decimal(string: "-1.05"))
        let rev1ZeroComm = stockFill(execId: "0000e1a7.67501234.01.01", price: 115, commission: 0)
        let rev2NoComm = stockFill(execId: "0000e1a7.67501234.01.02", price: Decimal(string: "115.25") ?? 115, commission: nil)
        let rev2WithComm = stockFill(execId: "0000e1a7.67501234.01.02", price: Decimal(string: "115.25") ?? 115, commission: Decimal(string: "-1.05"))

        // Same revision: known commission (even 0) beats unknown commission in both directions.
        #expect(rev1NoComm.joined(with: rev1WithComm) == rev1WithComm)
        #expect(rev1WithComm.joined(with: rev1NoComm) == rev1WithComm)
        #expect(rev1NoComm.joined(with: rev1ZeroComm) == rev1ZeroComm)
        #expect(rev1ZeroComm.joined(with: rev1NoComm) == rev1ZeroComm)

        // Later revision wins over earlier revision even before the later revision's commission arrives.
        #expect(rev1WithComm.joined(with: rev2NoComm) == rev2NoComm)
        #expect(rev2NoComm.joined(with: rev1WithComm) == rev2NoComm)

        // Later revision with commission wins over everything.
        #expect(rev2NoComm.joined(with: rev2WithComm) == rev2WithComm)
        #expect(rev2WithComm.joined(with: rev2NoComm) == rev2WithComm)
        #expect(rev2WithComm.joined(with: rev2WithComm) == rev2WithComm)
    }

    @Test("KeptFill from OrderExecution preserves stock, option, exact decimals, signed quantity, commission and realized result")
    func fromOrderExecution() throws {
        let option = try Contract.option(underlying: "NVDA", expiry: "20270115", strike: 150.5, right: .call, multiplier: 100, conId: 88_001)
        let when = day(2026, 12, 30).easternDate(hour: 14, minute: 20, second: 11)
        let exec = try OrderExecution(
            execId: "0000e1a7.67501234.01.01",
            orderId: 404,
            accountId: paper,
            contract: option,
            side: .sell,
            quantity: 2,
            price: 3.45,
            venue: "CBOE",
            timestamp: when,
            commission: 1.32,
            realizedPnL: 245.68
        )
        let kept = try #require(KeptFill(execution: exec))
        #expect(kept.account == paper)
        #expect(kept.execId == "0000e1a7.67501234.01.01")
        #expect(kept.fillId == "0000e1a7.67501234.01")
        #expect(kept.revision == 1)
        #expect(kept.orderId == 404)
        #expect(kept.time == when)
        #expect(kept.tradeDate == day(2026, 12, 30))
        #expect(kept.signedQuantity == -2)
        #expect(kept.price == Decimal(string: "3.45"))
        #expect(kept.commission == Decimal(string: "-1.32"))
        #expect(kept.realizedProfit == Decimal(string: "245.68"))
        #expect(kept.contract.conId == 88_001)
        #expect(kept.contract.option == RecordedContract.Option(expiry: day(2027, 1, 15), strike: Decimal(string: "150.5") ?? 0, right: .call, multiplier: 100))
        #expect(kept.amount == Decimal(string: "690"))
        #expect(kept.recordedTrade.codes == ["C"])
    }

    @Test("MacFile form stays 1, round-trips kept fills across accounts, rejects tampering, leaves out broken fills, and reads 0.0.7 files")
    func macFileFillsRoundTripAndValidation() throws {
        #expect(MacFile.form == 1)
        let mac = TestMac(0xA247)
        let optFill = KeptFill(
            account: live,
            execId: "0000e1a7.99990001.01.02",
            orderId: 505,
            contract: RecordedContract(
                symbol: "AAPL", conId: 77_001,
                option: .init(expiry: day(2027, 1, 15), strike: Decimal(string: "225.5") ?? 0, right: .put, multiplier: 100)
            ),
            time: day(2026, 12, 30).easternDate(hour: 15, minute: 10),
            tradeDate: day(2026, 12, 30),
            signedQuantity: -3,
            price: Decimal(string: "4.125") ?? 0,
            commission: Decimal(string: "-1.95"),
            realizedProfit: Decimal(string: "180.05")
        )
        let stkFill = stockFill(
            account: paper, execId: "0000e1a7.67501234.01.01", orderId: 101,
            signedQuantity: Decimal(string: "5.25") ?? 5, price: Decimal(string: "115.1234") ?? 115, commission: nil
        )
        let file = MacFile(
            keelVersion: "0.0.8", macName: "Desk", mac: mac.number, savedAt: mac.now,
            state: mac.state, history: StampedTable(), fills: [optFill, stkFill]
        )
        let encoded = try file.encoded()
        let decoded = try MacFile.read(encoded)
        #expect(decoded == file && decoded.leftOut.isEmpty)
        #expect(decoded.fills == [stkFill, optFill].sorted { ($0.account, $0.fillId) < ($1.account, $1.fillId) })
        #expect(try decoded.encoded() == encoded)

        // Top-level has `fills` beside `history`, and zero forbidden fields (no PIN, address, orders or positions).
        let jsonObject = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(Set(jsonObject.keys) == ["app", "check", "form", "keel", "mac", "savedAt", "content", "history", "fills"])
        let rawText = String(decoding: encoded, as: UTF8.self)
        for forbidden in ["gatewayHost", "gatewayPort", "lockout", "openOrders", "positions"] {
            #expect(!rawText.contains(forbidden))
        }

        // Changing a single digit inside `fills` fails the checksum check.
        let tampered = rawText.replacingOccurrences(of: "115.1234", with: "115.1235")
        #expect(tampered != rawText)
        #expect(throws: MacFileError.damaged) { try MacFile.read(Data(tampered.utf8)) }

        // Removing `fills` (as written by Keel 0.0.7) reads cleanly with empty `fills` and empty `leftOut`.
        var v007 = jsonObject
        v007["fills"] = nil
        let v007Data = MacFile.sealed(try JSONSerialization.data(withJSONObject: v007, options: .sortedKeys))
        let read007 = try MacFile.read(v007Data)
        #expect(read007.fills.isEmpty && read007.leftOut.isEmpty)

        // Broken fills or invalid accounts are left out and counted in `leftOut[.fills]`; valid fills survive with exact decimals.
        let brokenEntries = #"""
            "BADACCT|x.1":{"account":"NOT_AN_ACCOUNT","contract":{"names":["NVDA"],"symbol":"NVDA"},"execId":"x.1","orderId":1,"price":100,"signedQuantity":5,"time":1798643700,"tradeDate":{"day":30,"month":12,"year":2026}},
            "DU0000000|broken":{"not":"a fill"},
            "DU0000000|zero.qty":{"account":"DU0000000","contract":{"names":["NVDA"],"symbol":"NVDA"},"execId":"zero.qty","orderId":1,"price":100,"signedQuantity":0,"time":1798643700,"tradeDate":{"day":30,"month":12,"year":2026}},
            "DU0000000|wrong.key":{"account":"DU0000000","contract":{"names":["NVDA"],"symbol":"NVDA"},"execId":"other.01","orderId":1,"price":100,"signedQuantity":5,"time":1798643700,"tradeDate":{"day":30,"month":12,"year":2026}},
            """#
        let withBrokenText = rawText.replacingOccurrences(of: "\"fills\":{", with: "\"fills\":{" + brokenEntries)
        #expect(withBrokenText != rawText)
        let readBroken = try MacFile.read(MacFile.sealed(Data(withBrokenText.utf8)))
        #expect(readBroken.fills == decoded.fills)
        #expect(readBroken.leftOut == [.fills: 4])

        // Non-object `fills` fails as `.damaged`.
        var invalidFills = jsonObject
        invalidFills["fills"] = ["not", "an", "object"]
        #expect(throws: MacFileError.damaged) {
            try MacFile.read(MacFile.sealed(try JSONSerialization.data(withJSONObject: invalidFills, options: .sortedKeys)))
        }
    }

    @Test("TradeSums.joined: live wins over kept, statement wins over both, multi-part orders match one line, and 5,000 fills run fast")
    func joinedStatementsKeptAndLive() throws {
        let dec30 = day(2026, 12, 30)
        // Multi-part order 701: parts 1 & 2 are in the mid-day statement as one 10-share line; part 3 came after.
        let stmtLine = RecordedTrade(
            account: paper, contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
            time: dec30.easternDate(hour: 10, minute: 0, second: 3), tradeDate: dec30,
            signedQuantity: 10, price: 115, amount: -1_150, commission: -1, codes: ["O"]
        )
        let part1 = stockFill(execId: "0000e1a7.67501234.01.01", orderId: 701, day: dec30, hour: 10, minute: 0, second: 0, signedQuantity: 4, price: 115, commission: Decimal(string: "-0.40"))
        let part2 = stockFill(execId: "0000e1a7.67501234.02.01", orderId: 701, day: dec30, hour: 10, minute: 0, second: 5, signedQuantity: 6, price: 115, commission: Decimal(string: "-0.60"))
        let part3 = stockFill(execId: "0000e1a7.67501234.03.01", orderId: 701, day: dec30, hour: 15, minute: 0, second: 0, signedQuantity: 3, price: 116, commission: Decimal(string: "-0.35"))

        // Live execution for part 3 with updated commission -0.45 must win over the kept copy (-0.35).
        let livePart3 = try OrderExecution(
            execId: "0000e1a7.67501234.03.01", orderId: 701, accountId: paper,
            contract: try Contract.stock("NVDA", conId: 4_815_747), side: .buy, quantity: 3, price: 116,
            venue: "SMART", timestamp: dec30.easternDate(hour: 15, minute: 0, second: 0), commission: 0.45
        )
        let joined = TradeSums.joined(statements: [stmtLine], keptFills: [part1, part2, part3], fills: [livePart3])
        #expect(joined.trades.count == 2)
        #expect(joined.trades.reduce(Decimal.zero) { $0 + $1.signedQuantity } == 13)
        #expect(joined.fills.count == 1 && joined.keptFills.isEmpty)
        let added = try #require(joined.trades.first { $0.signedQuantity == 3 })
        #expect(added.commission == Decimal(string: "-0.45"))

        // Without live fills (after restart), part 3 comes from keptFills.
        let afterRestart = TradeSums.joined(statements: [stmtLine], keptFills: [part1, part2, part3], fills: [])
        #expect(afterRestart.trades.count == 2)
        #expect(afterRestart.trades.reduce(Decimal.zero) { $0 + $1.signedQuantity } == 13)
        #expect(afterRestart.fills.isEmpty && afterRestart.keptFills.count == 1)

        // Performance: 5,000 kept fills across a year + 5,000 statement trades join in well under a second.
        let jan2 = day(2026, 1, 2)
        var manyStatements: [RecordedTrade] = []
        var manyKept: [KeptFill] = []
        for idx in 0..<5_000 {
            let d = jan2.addingCalendarDays(idx / 20)
            let t = d.easternDate(hour: 10, minute: (idx % 20) * 2)
            manyStatements.append(RecordedTrade(
                account: paper, contract: RecordedContract(symbol: "AAPL", conId: 265_598),
                time: t, tradeDate: d, signedQuantity: 1, price: 200, amount: -200, commission: -1
            ))
            manyKept.append(stockFill(
                execId: String(format: "0000e1a7.%08x.01.01", idx + 1), orderId: idx + 1,
                symbol: "NVDA", conId: 4_815_747, day: d, hour: 11, minute: (idx % 20) * 2, signedQuantity: 1, price: 115
            ))
        }
        let elapsed = ContinuousClock().measure {
            let out = TradeSums.joined(statements: manyStatements, keptFills: manyKept)
            #expect(out.trades.count == 10_000)
        }
        #expect(elapsed < .seconds(1), "Joining 5,000 kept fills + 5,000 statements took \(elapsed)")
    }
}
