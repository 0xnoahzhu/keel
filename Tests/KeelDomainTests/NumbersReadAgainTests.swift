import Foundation
import KeelTestSupport
import Testing
@testable import KeelDomain

/// Figures that IBKR has not sent, and sums that lack a part: `docs/dev/reviews/READ-2.md`, "Numbers and time".
@Suite("A85: figures that are not there, in the calculations")
struct NumbersReadAgainTests {
    private static let now = TestClock.canonicalNow

    static func account(unrealized: Double = 5_000, realized: Double = 0, missing: Set<AccountFigureId> = [.dayPnL]) throws -> AccountFigures {
        try AccountFigures(
            accountId: "DU0000000", netLiquidation: 100_000, dayPnL: 0, unrealizedPnL: unrealized, realizedPnL: realized,
            excessLiquidity: 60_000, buyingPower: 200_000, initialMargin: 30_000, maintenanceMargin: 25_000, cash: 10_000,
            stockMarketValue: 90_000, optionMarketValue: 0, equityWithLoan: 100_000, availableFunds: 70_000, leverage: 0.9, dayTradesRemaining: 3
        ).marked(missing: missing, isAccountReady: true)
    }

    static func row(
        _ symbol: String, day: Double?, realizedToday: Double? = nil, price: Double? = 100, quantity: Decimal = 100, beta: Double? = 1
    ) throws -> PositionRow {
        let position = try Position(id: symbol, contract: Contract.stock(symbol), quantity: quantity, averagePrice: 90, marketPrice: price, dayPnL: day)
        let quotes = price.map { [symbol: Quote(symbol: symbol, last: $0)] } ?? [:]
        let fills = try realizedToday.map {
            [try OrderExecution(
                execId: symbol, orderId: 1, accountId: "DU0000000", contract: Contract.stock(symbol), side: .sell, quantity: 1, price: 100,
                venue: "SMART", timestamp: now, realizedPnL: $0
            )]
        }
        let rows = PortfolioCalculator.positionRows(
            positions: [position], quotesBySymbol: quotes, todaysFills: fills, betasBySymbol: beta.map { [symbol: $0] } ?? [:],
            referenceTradeDate: SessionSchedule.usEquities.tradeDate(at: now), now: now, usesStoredValuation: true
        )
        return try #require(rows.first)
    }

    @Test("NUM2-1: the rows stand for the day of the account only while every one has its figure")
    func dayOfTheRows() throws {
        let snapshot = try Self.account()
        let partly = [try Self.row("AAA", day: 400), try Self.row("BBB", day: nil, price: nil)]
        let merged = AccountProjection.mergingLivePnL(snapshot: snapshot, positionRows: partly)
        #expect(merged.missing.contains(.dayPnL) && merged.unrealizedPnL == 5_000)
        // The header puts the same rows on the merged figures once more.
        let tile = AccountProjection.project(snapshot: merged, positionRows: partly).heroTiles.first { $0.id == .dayPnL }
        #expect(tile?.formattedValue == KeelFormat.emDash && tile?.subtitle == nil)

        let whole = [try Self.row("AAA", day: 400)]
        let known = AccountProjection.mergingLivePnL(snapshot: snapshot, positionRows: whole)
        #expect(known.dayPnL == 400 && !known.missing.contains(.dayPnL))
        #expect(known.unrealizedPnL == 5_000, "IBKR's own figure holds the day already")
        #expect(AccountProjection.mergingLivePnL(snapshot: known, positionRows: whole) == known)
    }

    @Test("NUM2-1: a live day without a live unrealized figure is not added to the one that IBKR sent")
    func liveDayAlone() throws {
        let live = LiveAccountPnLUpdate(dayPnL: 400)
        #expect(AccountProjection.mergingLivePnL(snapshot: try Self.account(), livePnL: live).unrealizedPnL == 5_000)
        // A snapshot that knows its day moves with it, as before.
        let known = try Self.account(missing: []).withLive(dayPnL: 100, unrealizedPnL: 5_000)
        #expect(AccountProjection.mergingLivePnL(snapshot: known, livePnL: live).unrealizedPnL == 5_300)
    }

    @Test("NUM2-1: what was closed today is in no row, so the rows do not stand for the account then")
    func closedToday() throws {
        let rows = [try Self.row("AAA", day: 100)]
        for snapshot in [try Self.account(realized: -2_000), try Self.account(missing: [.dayPnL, .realizedPnL])] {
            #expect(AccountProjection.mergingLivePnL(snapshot: snapshot, positionRows: rows).missing.contains(.dayPnL))
        }
        let sold = [try Self.row("AAA", day: 100, realizedToday: 12)]
        #expect(AccountProjection.mergingLivePnL(snapshot: try Self.account(), positionRows: sold).missing.contains(.dayPnL))
    }

    @Test("NUM2-1: a day that IBKR has not sent does not move the net liquidation that the shares are measured with")
    func shareOfNetLiquidation() throws {
        let position = try Position(contract: Contract.stock("AAA"), quantity: 100, averagePrice: 90, marketPrice: nil, dayPnL: 10_000)
        func share(_ account: AccountFigures) -> Double? {
            PortfolioCalculator.positionRows(
                positions: [position], quotesBySymbol: ["AAA": Quote(symbol: "AAA", last: 100)], account: account,
                referenceTradeDate: SessionSchedule.usEquities.tradeDate(at: Self.now), now: Self.now, usesStoredValuation: true
            ).first?.percentOfNetLiquidation
        }
        #expect(share(try Self.account()) == 10)
        #expect(share(try Self.account(missing: [])) == 9.09)
    }

    @Test("NUM2-4: a position without a price is in no sum, one without a beta is reckoned with 1, and both are named")
    func whatIfGaps() throws {
        let account = try Self.account(missing: [])
        func scenario(_ rows: [PositionRow]) -> StressScenario { WhatIfEngine.evaluate(movePercent: -5, rows: rows, account: account, now: Self.now) }
        let priced = try Self.row("BBB", day: 0, price: 100, quantity: 200)
        let gap = scenario([try Self.row("AAA", day: 0, price: nil), priced])
        #expect(gap.totalPnL == -1_000 && gap.unmovedPositionIds == ["AAA"] && gap.assumedBetaPositionIds.isEmpty && gap.mark == "* ")
        #expect(gap.rows.first?.scenarioPnL == nil && gap.rows.first?.shareOfMovePercent == nil && gap.topContributors.map(\.id) == ["BBB"])
        let tiles = AccountProjection.project(snapshot: account, stressScenario: gap).heroTiles
        #expect(tiles.first { $0.id == .netLiquidation }?.scenarioProjectionText == "\u{2192} * 99,000.00")

        let assumed = scenario([try Self.row("AAA", day: 0, beta: nil), priced])
        #expect(assumed.totalPnL == -1_500 && assumed.assumedBetaPositionIds == ["AAA"] && assumed.unmovedPositionIds.isEmpty)

        let whole = scenario([priced])
        #expect(whole.mark.isEmpty && whole.netLiquidationAfter == 99_000)
        let none = scenario([try Self.row("AAA", day: 0, price: nil)])
        #expect(!none.isTotalKnown)
        #expect(AccountProjection.project(snapshot: account, stressScenario: none).heroTiles.allSatisfy { $0.scenarioProjectionText == nil })
        #expect(scenario([]).isTotalKnown)
    }

    @Test("NUM2-4: no day after the move is made of a day that IBKR has not sent")
    func whatIfWithoutADay() throws {
        let rows = [try Self.row("BBB", day: nil)]
        #expect(WhatIfEngine.evaluate(rows: rows, account: try Self.account(), now: Self.now).dayPnLAfter == nil)
        #expect(WhatIfEngine.evaluate(rows: rows, account: try Self.account(missing: []), now: Self.now).dayPnLAfter == -500)
    }

    @Test("NUM2-2: the line under an alert on the day's result says nothing while IBKR has not sent one")
    func alertWithoutADay() throws {
        func line(_ account: AccountFigures) -> String {
            AlertKindCatalog.shared.nowText(
                for: .accountDayPnLBelow, parameters: [.value: .number(-2_500)], context: AlertSubjectContext(subject: .account, account: account)
            )
        }
        #expect(try line(Self.account()).isEmpty)
        #expect(try line(Self.account(missing: []).withLive(dayPnL: 400, unrealizedPnL: 0)).contains("400"))
    }

    @Test("NUM2-X3: compact figures never say 1000 of a unit", arguments: [
        (999_499.0, "999k"), (999_500, "1M"), (999_600, "1M"), (999_499_999, "999M"), (999_500_000, "1B"), (999_700_000, "1B"), (1_500, "1.5k")
    ])
    func compact(value: Double, text: String) {
        #expect(KeelFormat.compact(value) == text)
        #expect(KeelFormat.compact(-value) == KeelFormat.minusSign + text)
    }

    @Test("NUM2-X1: a fill that turns a position closed what was held before it, and no more")
    func turningFill() throws {
        let contract = try Contract.stock("NVDA"), day = SessionSchedule.usEquities.tradeDate(at: Self.now)
        func fill(_ id: String, _ side: OrderSide, _ quantity: Decimal, _ price: Double, minutes: Double, realized: Double?) throws -> OrderExecution {
            try OrderExecution(
                execId: id, orderId: 1, accountId: "DU0000000", contract: contract, side: side, quantity: quantity, price: price,
                venue: "SMART", timestamp: Self.now.addingTimeInterval(minutes * 60), commission: 1, realizedPnL: realized
            )
        }
        // Held 100 at 10.00, sold 200, bought back 40 of the 100 that are short now.
        let fills = [try fill("back", .buy, 40, 11, minutes: 5, realized: 39), try fill("turn", .sell, 200, 12, minutes: 0, realized: 199.5)]
        let short = try Position(contract: contract, quantity: -60, averagePrice: 12)
        let turned = CardClosings.turning(fills: fills, positions: [short])
        #expect(turned == ["turn": 100])

        let trades = try fills.map { try #require(RecordedTrade($0, tradeDate: day)) }
        let turn = trades[1].id
        // Neither without a history nor with one that knows the purchase is the whole size called closed.
        let bought = RecordedTrade(
            account: "DU0000000", contract: RecordedContract(contract), time: Self.now.addingTimeInterval(-90 * 86_400),
            tradeDate: day.addingCalendarDays(-90), signedQuantity: 100, price: 10, amount: -1_000, commission: 0, realizedProfit: nil, codes: ["O"]
        )
        for history in [[], [bought]] {
            let book = CardBook(trades: history + trades, turned: [turn: 100], today: day)
            let closing = try #require(book.closings[turn])
            #expect(closing.quantity == 100 && closing.averageCost == 10 && closing.percent == Decimal(string: "19.95") && closing.isLong)
            #expect(closing.began == history.first?.tradeDate)
            let card = try book.facts(.trade(turn)).get()
            #expect(card.lines.first == .boughtAt(10) && card.quantity == 100)
            #expect(book.closings[trades[0].id]?.isLong == false && book.closings[trades[0].id]?.left == 60)
        }
        // A sale of all or of a part turns nothing.
        #expect(CardClosings.turning(fills: [fills[1]], positions: []).isEmpty)
        #expect(CardClosings.turning(fills: [fills[1]], positions: [try Position(contract: contract, quantity: 50, averagePrice: 10)]).isEmpty)
    }

    @Test("NUM2-X2: the change of the day on a card comes from the quote where the position has no close of the day before")
    func changeOfTheDay() throws {
        let position = try Position(contract: Contract.stock("NVDA"), quantity: 100, averagePrice: 150, marketPrice: 184.35, dayPnL: 435, unrealizedPnL: 3_435)
        let book = CardBook(trades: [], today: SessionSchedule.usEquities.tradeDate(at: Self.now))
        func lines(_ closes: [String: Double], _ subject: CardSubject) throws -> [CardLine] {
            try book.facts(subject, account: CardAccount(
                positions: [position], dayResult: 435, netLiquidation: 100_435, previousCloses: closes
            )).get().lines
        }
        let change = (Decimal(string: "184.35")! - 180) / 180 * 100
        #expect(try lines([position.id: 180], .position(position.id)).last == .changeToday(change))
        #expect(try lines([:], .position(position.id)).last == .changeToday(nil))
        #expect(try lines([position.id: 180], .today).last == .bestToday(symbol: "NVDA", percent: change))
    }

    @Test("NUM2-5: a fill of the evening counts through midnight to 8:00 PM of the next day")
    func fillOfTheEvening() throws {
        let tuesday = TradeDate(year: 2026, month: 12, day: 1), wednesday = tuesday.addingCalendarDays(1)
        let fill = try OrderExecution(
            execId: "e", orderId: 1, accountId: "DU0000000", contract: Contract.stock("NVDA"), side: .sell, quantity: 1, price: 1,
            venue: "OVERNIGHT", timestamp: tuesday.easternDate(hour: 21, minute: 30)
        )
        for (moment, counts) in [
            (tuesday.easternDate(hour: 23, minute: 0), true), (wednesday.easternDate(hour: 0, minute: 1), true),
            (wednesday.easternDate(hour: 19, minute: 59), true), (wednesday.easternDate(hour: 20, minute: 0), false)
        ] {
            #expect(fill.isOfRunningDay(at: moment) == counts)
        }
    }

    @Test("JOIN2-2: an option that has stopped trading on its last day is no risk any more")
    func stoppedTrading() throws {
        let day = TradeDate(year: 2026, month: 12, day: 4)
        let call = try Contract.option(underlying: "NVDA", expiry: "20261204", strike: 185, right: .call)
        func risks(hour: Int, minute: Int) throws -> [RiskAlert] {
            let now = day.easternDate(hour: hour, minute: minute)
            return OptionRiskEvaluator.evaluate(
                positions: [try Position(contract: call, quantity: -1, averagePrice: 3)],
                quotesBySymbol: ["NVDA": Quote(symbol: "NVDA", last: 186)],
                referenceTradeDate: SessionSchedule.usEquities.tradeDate(at: now), now: now
            )
        }
        #expect(try !risks(hour: 15, minute: 59).isEmpty)
        #expect(try risks(hour: 16, minute: 0).isEmpty && risks(hour: 20, minute: 10).isEmpty)
    }
}
