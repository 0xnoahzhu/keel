import Foundation
import Testing
@testable import KeelDomain

/// Exact decimal math for settled options and dividends beside diluted cost (`design/r13/DILUTED-COST.md`, A238).
@Suite("KeelDomain A238: TrueCost with options and dividends")
struct TrueCostExtrasA238Tests {
    private let start = TradeDate(year: 2026, month: 6, day: 1)

    /// `signedQuantity amount commission` (exact `Decimal` strings, one trade per day).
    private func optionTrades(_ lines: String...) throws -> [TrueCostTrade] {
        try lines.enumerated().map { place, line in
            let parts = try line.split(separator: " ").map { try #require(Decimal(string: String($0))) }
            return TrueCostTrade(
                day: start.addingCalendarDays(place),
                signedQuantity: parts[0],
                amount: parts[1],
                commission: parts.count > 2 ? parts[2] : 0
            )
        }
    }

    private func stockCost(_ lines: String..., held: Decimal) throws -> TrueCost {
        let trades = try lines.enumerated().map { place, line -> TrueCostTrade in
            let parts = try line.split(separator: " ").map { try #require(Decimal(string: String($0))) }
            return TrueCostTrade(
                day: start.addingCalendarDays(place),
                signedQuantity: parts[0],
                amount: -parts[0] * parts[1],
                commission: parts.count > 2 ? -parts[2] : 0
            )
        }
        return try #require(TrueCost.outcome(of: trades, held: held).cost)
    }

    private func dec(_ text: String) -> Decimal {
        Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))!
    }

    @Test("Closed options with a gain and a loss, commissions included")
    func closedGainAndLoss() throws {
        let base = try stockCost("100 100", held: 100)
        // Bought 2 @ 7.40 (-1480, comm -1.30), sold 2 @ 11.85 (+2370, comm -1.30) -> +887.40
        let gain = TrueCostExtras.OptionSeries(trades: try optionTrades("2 -1480 -1.30", "-2 2370 -1.30"), held: 0)
        // Bought 1 @ 5.00 (-500, comm -1.00), sold 1 @ 3.00 (+300, comm -1.00) -> -202.00
        let loss = TrueCostExtras.OptionSeries(trades: try optionTrades("1 -500 -1.00", "-1 300 -1.00"), held: 0)
        let extras = TrueCostExtras.evaluate(options: [gain, loss], dividends: [])
        #expect(extras.options == .settled(net: dec("685.40"), hasSettled: true))
        #expect(!extras.hasOpenOptions)
        #expect(base.perShare == 100)
        #expect(base.perShare(with: extras) == dec("93.146"))
    }

    @Test("Expired long and expired short options")
    func expiredLongAndShort() throws {
        let base = try stockCost("100 100", held: 100)
        let expiredLong = TrueCostExtras.OptionSeries(trades: try optionTrades("2 -1030 -1.30", "-2 0 0"), held: 0)
        let expiredShort = TrueCostExtras.OptionSeries(trades: try optionTrades("-1 910 -1.00", "1 0 0"), held: 0)
        let extras = TrueCostExtras.evaluate(options: [expiredLong, expiredShort], dividends: [])
        #expect(extras.options == .settled(net: dec("-122.30"), hasSettled: true))
        #expect(!extras.hasOpenOptions)
        #expect(base.perShare(with: extras) == dec("101.223"))
    }

    @Test("Assigned put: diluted cost 100.00, with options 97.00")
    func assignedPut() throws {
        let base = try stockCost("100 100", held: 100)
        // Sold 1 put strike 100 @ 3.00 (+300), assigned (+1 @ 0, realized P/L is 0 in IBKR but trade cash flow is +300).
        let assigned = TrueCostExtras.OptionSeries(trades: try optionTrades("-1 300 0", "1 0 0"), held: 0)
        let extras = TrueCostExtras.evaluate(options: [assigned], dividends: [])
        #expect(base.perShare == 100)
        #expect(extras.options == .settled(net: 300, hasSettled: true))
        #expect(base.perShare(with: extras) == 97)
    }

    @Test("Exercised call: premium raises cost per share while diluted cost stays at strike")
    func exercisedCall() throws {
        let base = try stockCost("100 100", held: 100)
        // Bought 1 call strike 100 @ 4.00 (-400, comm -1), exercised (-1 @ 0).
        let exercised = TrueCostExtras.OptionSeries(trades: try optionTrades("1 -400 -1", "-1 0 0"), held: 0)
        let extras = TrueCostExtras.evaluate(options: [exercised], dividends: [])
        #expect(base.perShare == 100)
        #expect(extras.options == .settled(net: -401, hasSettled: true))
        #expect(base.perShare(with: extras) == dec("104.01"))
    }

    @Test("Partly closed option counts only the closed part at the average of its opening; rest stays open")
    func partlyClosed() throws {
        // Bought 2 @ 4.00 (-800, comm -1) and 2 @ 6.00 (-1200, comm -1) -> 4 open at -2002 (avg -500.50 each).
        // Sold 1 @ 8.00 (+800, comm -0.50) -> settled part = -500.50 + 799.50 = +299.00; 3 still open.
        let longPartial = TrueCostExtras.OptionSeries(
            trades: try optionTrades("2 -800 -1", "2 -1200 -1", "-1 800 -0.50"),
            held: 3
        )
        let extras = TrueCostExtras.evaluate(options: [longPartial], dividends: [])
        #expect(extras.options == .settled(net: dec("299.00"), hasSettled: true))
        #expect(extras.hasOpenOptions)

        // Short option partly closed: sold 4 @ 6.00 (+2400, comm -2) -> avg +599.50; bought back 1 @ 2.00 (-200, comm -0.65) -> +398.85.
        let shortPartial = TrueCostExtras.OptionSeries(
            trades: try optionTrades("-4 2400 -2", "1 -200 -0.65"),
            held: -3
        )
        let shortExtras = TrueCostExtras.evaluate(options: [shortPartial], dividends: [])
        #expect(shortExtras.options == .settled(net: dec("398.85"), hasSettled: true))
        #expect(shortExtras.hasOpenOptions)

        // Closing the rest later adds up to the exact total cash flow with zero rounding drift (even with 1/3 fractions).
        let closedAfterPartial = TrueCostExtras.OptionSeries(
            trades: try optionTrades("3 -1000 -1", "-1 500 -0.50", "-2 900 -1"),
            held: 0
        )
        let whole = TrueCostExtras.evaluate(options: [closedAfterPartial], dividends: [])
        #expect(whole.options == .settled(net: dec("397.50"), hasSettled: true))
        #expect(!whole.hasOpenOptions)
    }

    @Test("Still open option is not counted, and flags open options")
    func stillOpen() throws {
        let open = TrueCostExtras.OptionSeries(trades: try optionTrades("-2 1960 -1.30"), held: -2)
        let extras = TrueCostExtras.evaluate(options: [open], dividends: [])
        #expect(extras.options == .settled(net: 0, hasSettled: false))
        #expect(extras.hasOpenOptions)
        #expect(!extras.isShown)

        // Open option with no trades in statements (opened earlier or in a gap) also flags open options without mismatch.
        let heldOnly = TrueCostExtras.OptionSeries(trades: [], held: 2)
        let heldExtras = TrueCostExtras.evaluate(options: [heldOnly], dividends: [])
        #expect(heldExtras.options == .settled(net: 0, hasSettled: false))
        #expect(heldExtras.hasOpenOptions)
        #expect(!heldExtras.isShown)
    }

    @Test("Option opened before the first statement does not add up and gives no total")
    func openedBeforeFirstStatement() throws {
        let base = try stockCost("100 100", held: 100)
        // Closed without opening trade.
        let closedOnly = TrueCostExtras.OptionSeries(trades: try optionTrades("-2 1600 -1.30"), held: 0)
        let mismatch = TrueCostExtras.evaluate(options: [closedOnly], dividends: [50])
        #expect(mismatch.options == .mismatch)
        #expect(mismatch.isShown)
        #expect(mismatch.net == nil)
        #expect(base.perShare(with: mismatch) == nil)
        // Partly closed from a pre-statement position.
        let partialBefore = TrueCostExtras.OptionSeries(trades: try optionTrades("-1 800 -0.65"), held: 1)
        #expect(TrueCostExtras.evaluate(options: [partialBefore], dividends: []).options == .mismatch)
    }

    @Test("Mini or adjusted option fill uses its own multiplier")
    func optionFillMultiplier() throws {
        let account = AccountNumber(written: "DU0000000")
        let mini = try Contract.option(underlying: "AAPL", expiry: "20261218", strike: 200, right: .call, multiplier: 10)
        let adjusted = try Contract.option(underlying: "AAPL", expiry: "20261218", strike: 200, right: .put, multiplier: 50)
        let time = start.easternDate(minuteOfDay: 600)
        let buyMini = try OrderExecution(
            execId: "m1", orderId: 1, accountId: account, contract: mini, side: .buy, quantity: 2, price: 3.5,
            venue: "SMART", timestamp: time, commission: 0.65
        )
        let sellMini = try OrderExecution(
            execId: "m2", orderId: 2, accountId: account, contract: mini, side: .sell, quantity: 2, price: 5.0,
            venue: "SMART", timestamp: time.addingTimeInterval(60), commission: 0.65
        )
        let sellAdj = try OrderExecution(
            execId: "a1", orderId: 3, accountId: account, contract: adjusted, side: .sell, quantity: 1, price: 4.0,
            venue: "SMART", timestamp: time, commission: 1.0
        )
        let buyAdj = try OrderExecution(
            execId: "a2", orderId: 4, accountId: account, contract: adjusted, side: .buy, quantity: 1, price: 1.0,
            venue: "SMART", timestamp: time.addingTimeInterval(60), commission: 1.0
        )
        // Mini: -2*3.5*10 - 0.65 + 2*5.0*10 - 0.65 = -70.65 + 99.35 = +28.70
        // Adjusted: +1*4.0*50 - 1.0 - 1*1.0*50 - 1.0 = +199 - 51 = +148.00
        let extras = TrueCostExtras.evaluate(options: [
            .init(trades: [TrueCostTrade(buyMini), TrueCostTrade(sellMini)], held: 0),
            .init(trades: [TrueCostTrade(sellAdj), TrueCostTrade(buyAdj)], held: 0)
        ], dividends: [])
        #expect(extras.options == .settled(net: dec("176.70"), hasSettled: true))
    }

    @Test("Dividends with tax, reversal, in lieu on short, reinvested, only/neither, and short stock")
    func dividendsAndShortStock() throws {
        // Dividends with withholding tax and partial reversal.
        let longStock = try stockCost("100 100", held: 100)
        let withTax = TrueCostExtras.evaluate(options: [], dividends: [dec("100"), dec("-15")])
        #expect(withTax.dividends == 85 && withTax.hasDividends && !withTax.options.hasSettled && withTax.isShown)
        #expect(longStock.perShare(with: withTax) == dec("99.15"))

        // Full reversal cancels back to zero -> not shown.
        let reversed = TrueCostExtras.evaluate(options: [], dividends: [dec("50"), dec("-50")])
        #expect(reversed.dividends == 0 && !reversed.hasDividends && !reversed.isShown)

        // Reinvested dividend: bought 100 @ 100, +200 cash dividend reinvested as 2 shares @ 100.
        let dripStock = try stockCost("100 100", "2 100", held: 102)
        #expect(dripStock.perShare == 100)
        let dripExtras = TrueCostExtras.evaluate(options: [], dividends: [200])
        #expect(KeelFormat.money(try #require(dripStock.perShare(with: dripExtras))) == "98.04")

        // Short stock: option gain raises break-even price; payment in lieu lowers it.
        let shortStock = try stockCost("-100 50", held: -100)
        #expect(shortStock.perShare == 50)
        let shortGain = TrueCostExtras.evaluate(
            options: [.init(trades: try optionTrades("-1 300 0", "1 -100 0"), held: 0)],
            dividends: [dec("-50")]
        )
        // Net extra = +200 - 50 = +150; for short 100 @ 50 -> (5000 + 150) / 100 = 51.50
        #expect(shortStock.perShare(with: shortGain) == dec("51.50"))
        // Pure payment in lieu on short: -50 -> 49.50
        let inLieuOnly = TrueCostExtras.evaluate(options: [], dividends: [dec("-50")])
        #expect(shortStock.perShare(with: inLieuOnly) == dec("49.50"))
    }

    @Test("MacFile keeps dividends on RecordedStatement and decodes older files without dividends as nil")
    func macFileDividendsRoundTrip() throws {
        let account = AccountNumber(written: "DU0000000")
        let day = TradeDate(year: 2026, month: 7, day: 7)
        let dividend = RecordedDividend(
            account: account, kind: .dividend, contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
            day: day, amount: dec("85.50"), number: 1
        )
        let tax = RecordedDividend(
            account: account, kind: .withholdingTax, contract: RecordedContract(symbol: "NVDA", conId: 4_815_747),
            day: day, amount: dec("-12.83"), number: 1
        )
        let statement = RecordedStatement(
            account: account, period: day...day, generatedAt: day.easternDate(hour: 20, minute: 0),
            trades: [], dividends: [dividend, tax]
        )
        var history = StampedTable<RecordedStatement>()
        let mac = MacNumber(0xAB)
        let now = day.easternDate(hour: 21, minute: 0)
        history.put(statement, at: now, on: mac)
        let file = MacFile(keelVersion: "0.0.6", macName: "Mac", mac: mac, savedAt: now, state: PersonState(untouched: PersonData()), history: history)
        let decoded = try MacFile.read(file.encoded())
        #expect(decoded.history.things == [statement])
        #expect(decoded.history.things.first?.dividends == [dividend, tax])

        // Older 0.0.5 statement JSON has no "dividends" key -> decodes with `dividends == nil`.
        let legacyJSON = """
        {"account":"DU0000000","cancelled":[],"firstDay":{"day":7,"month":7,"year":2026},"lastDay":{"day":7,"month":7,"year":2026},"trades":[]}
        """
        let legacy = try JSONDecoder().decode(RecordedStatement.self, from: Data(legacyJSON.utf8))
        #expect(legacy.dividends == nil)
    }
}
