import Foundation
import Testing
@testable import KeelDomain

// MARK: - Minimal KeelBroker Stub Verifying Default Protocol Extensions (`PLAN.md` T26)

private actor DefaultExtensionProbeBroker: KeelBroker {
    private(set) var subscribedBatches: [[Contract]] = []
    private(set) var unsubscribedBatches: [[Contract]] = []

    func connect() async throws {}
    func disconnect() async {}
    nonisolated func events() -> AsyncStream<BrokerEvent> {
        AsyncStream { $0.finish() }
    }
    func connectionState() async -> BrokerConnectionState { .disconnected }
    func gatewayInfo() async -> GatewayInfoSnapshot { GatewayInfoSnapshot() }
    func accountFigures() async -> AccountFigures {
        try! AccountFigures(
            accountId: "DU7000000",
            netLiquidation: 50_000,
            dayPnL: 0,
            unrealizedPnL: 0,
            realizedPnL: 0,
            excessLiquidity: 40_000,
            buyingPower: 160_000,
            initialMargin: 10_000,
            maintenanceMargin: 10_000,
            cash: 50_000,
            stockMarketValue: 0,
            optionMarketValue: 0,
            equityWithLoan: 50_000,
            availableFunds: 40_000,
            leverage: 0,
            dayTradesRemaining: 3
        )
    }
    func positions() async -> [Position] { [] }
    func openOrders() async -> [Order] { [] }
    func completedOrders() async -> [CompletedOrder] { [] }
    func executions(lastNDays: Int) async -> [OrderExecution] { [] }
    func quoteAtFill(contract: Contract, at: Date) async -> BidAskSnapshot? { nil }

    func subscribeQuotes(_ contracts: [Contract]) async {
        subscribedBatches.append(contracts)
    }

    func unsubscribeQuotes(_ contracts: [Contract]) async {
        unsubscribedBatches.append(contracts)
    }

    func subscribeDepth(_ contract: Contract, rows: Int) async {}
    func unsubscribeDepth(_ contract: Contract) async {}
    func subscribeTimeAndSales(_ contract: Contract) async {}
    func unsubscribeTimeAndSales(_ contract: Contract) async {}
    func bars(contract: Contract, interval: BarInterval, query: BarQuery, extendedHours: Bool, keepUpToDate: Bool) async throws -> [Bar] { [] }
    func stopLiveBars(contract: Contract, interval: BarInterval, extendedHours: Bool) async {}
    func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket] { [] }
    func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec] { [] }
    func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot {
        throw BrokerError.unknownSymbol(underlying)
    }
    func calculateOptionModel(contract: Contract, optionPrice: Double?, impliedVol: Double?, spot: Double) async throws -> OptionModelQuote {
        throw BrokerError.unknownSymbol(contract.symbol)
    }
    func newsProviders() async -> [NewsProvider] { [] }
    func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline] { [] }
    func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody {
        throw BrokerError.articleNotFound(providerCode: providerCode, articleId: articleId)
    }
    func bulletins() async -> [ExchangeBulletin] { [] }
    func scannerDescriptors() async -> [ScannerDescriptor] { [] }
    func runScanner(code: String, limit: Int) async throws -> [ScannerRow] { [] }
    func searchSymbols(query: String) async throws -> [SymbolSearchMatch] { [] }
    func contractMetadata(for contract: Contract) async throws -> ContractMetadata {
        throw BrokerError.unknownSymbol(contract.symbol)
    }
    func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview {
        throw BrokerError.notConnected
    }
    func placeOrder(_ request: BrokerOrderRequest) async throws -> Order {
        throw BrokerError.notConnected
    }
    func modifyOrder(id: String, patch: BrokerOrderPatch) async throws -> Order {
        throw BrokerError.notConnected
    }
    func cancelOrder(id: String) async throws {}
    func cancelAllOrders() async throws {}
    func exerciseOption(_ request: OptionExerciseRequest) async throws {}
}

@Suite("KeelDomain T26 — Pure Calculations on a Synthetic Second Market")
struct T26CalculationsTests {

    @Test("KeelBroker protocol defaults throw on tradingSchedule and volatilityHistory and forward role quote subscriptions")
    func keelBrokerDefaultExtensions() async throws {
        let probe = DefaultExtensionProbeBroker()
        let broker: any KeelBroker = probe
        let zzta = try Contract.stock("ZZTA", conId: 9_100_001, name: "Zeta Industrial Corp", primaryExchange: "NYSE")

        await #expect(throws: BrokerError.self) {
            _ = try await broker.tradingSchedule(for: zzta, lastDays: 10)
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.volatilityHistory(for: zzta, kind: .implied, lastDays: 30)
        }
        await #expect(throws: BrokerError.self) {
            _ = try await broker.volatilityHistory(for: zzta, kind: .realized, lastDays: 30)
        }

        await broker.subscribeQuotes([zzta], for: .alert)
        await broker.unsubscribeQuotes([zzta], for: .alert)

        let subs = await probe.subscribedBatches
        let unsubs = await probe.unsubscribedBatches
        #expect(subs == [[zzta]])
        #expect(unsubs == [[zzta]])
        #expect(VolatilityKind.implied.ibWhatToShow == "OPTION_IMPLIED_VOLATILITY")
        #expect(VolatilityKind.realized.ibWhatToShow == "HISTORICAL_VOLATILITY")
        #expect(VolatilityKind.historical == .realized)
    }

    @Test("BarStatistics computes dayStats up to a moment, 52-week range, average volume, sparkline, session volume profile, and IV rank/percentile on a synthetic 2024 market")
    func barStatisticsOnSynthetic2024Market() throws {
        // Synthetic market in July 2024 (including Tue Jul 2 full day, Wed Jul 3 half day, Thu Jul 4 Independence Day holiday, Fri Jul 5 trading day).
        let jul2 = TradeDate(year: 2024, month: 7, day: 2)
        let jul5 = TradeDate(year: 2024, month: 7, day: 5)

        // Build 300 daily bars ending on Fri Jul 5, 2024 for synthetic symbol `ZZTA` trading around $40..$95.
        let clock = TestClock(now: jul5.easternDate(hour: 14, minute: 30))
        let calendar = TradingCalendar(schedule: .usEquities, clock: clock)
        let dailyDates = calendar.tradingDays(count: 300, endingAt: jul5)
        #expect(dailyDates.count == 300)
        #expect(dailyDates.last == jul5)

        var dailyBars: [Bar] = []
        for (idx, td) in dailyDates.enumerated() {
            // Earlier 48 bars outside the 252-day 52-week window have an extreme high of 150.00 and low of 10.00 that must NOT leak into the 252-day range.
            let isOutside52Week = idx < (dailyDates.count - 252)
            let base = isOutside52Week ? 30.0 : (45.0 + Double(idx - 48) * 0.2)
            let low = isOutside52Week ? 10.0 : (base - 1.5)
            let high = isOutside52Week ? 150.0 : (base + 2.5)
            let vol = isOutside52Week ? 9_000_000 : (500_000 + (idx % 10) * 100_000)
            dailyBars.append(
                Bar(
                    timestamp: td.easternDate(hour: 9, minute: 30),
                    open: base,
                    high: high,
                    low: low,
                    close: base + 0.5,
                    volume: vol,
                    vwap: base + 0.25,
                    interval: .day1,
                    session: SessionKind.regular.rawValue
                )
            )
        }

        let w52 = try #require(BarStatistics.week52Range(dailyBars: dailyBars))
        // Within the last 252 bars (`idx == 48..299`): min low at idx 48 (`45.0 - 1.5 = 43.5`), max high at idx 299 (`45.0 + 251*0.2 + 2.5 = 97.7`).
        #expect(abs(w52.low - 43.5) < 1e-9)
        #expect(abs(w52.high - 97.7) < 1e-9)

        // Average volume over trailing 10 completed days excluding active `jul5`.
        let completed10 = Array(dailyBars.dropLast().suffix(10))
        let expectedAvgVol = Int((Double(completed10.reduce(0) { $0 + $1.volume }) / 10.0).rounded())
        let computedAvgVol = try #require(
            BarStatistics.averageVolume(dailyBars: dailyBars, tradingDays: 10, excludingTradeDate: jul5)
        )
        #expect(computedAvgVol == expectedAvgVol)

        // Build intraday 5m bars on `jul5` across Pre-market (9:20, 9:25) and Regular (9:30, 9:35, 9:40, 9:45).
        let prevClose = 82.00
        let intraday: [Bar] = [
            Bar(timestamp: jul2.easternDate(hour: 15, minute: 55), open: 81.50, high: 82.10, low: 81.40, close: prevClose, volume: 10_000, interval: .minute5, session: SessionKind.regular.rawValue),
            Bar(timestamp: jul5.easternDate(hour: 9, minute: 20), open: 82.20, high: 82.60, low: 82.10, close: 82.50, volume: 2_000, interval: .minute5, session: SessionKind.pre.rawValue),
            Bar(timestamp: jul5.easternDate(hour: 9, minute: 25), open: 82.50, high: 83.00, low: 82.40, close: 82.90, volume: 3_000, interval: .minute5, session: SessionKind.pre.rawValue),
            Bar(timestamp: jul5.easternDate(hour: 9, minute: 30), open: 83.00, high: 84.20, low: 82.80, close: 84.00, volume: 10_000, interval: .minute5, session: SessionKind.regular.rawValue),
            Bar(timestamp: jul5.easternDate(hour: 9, minute: 35), open: 84.00, high: 85.50, low: 83.90, close: 85.00, volume: 20_000, interval: .minute5, session: SessionKind.regular.rawValue),
            Bar(timestamp: jul5.easternDate(hour: 9, minute: 40), open: 85.00, high: 85.20, low: 83.40, close: 83.60, volume: 10_000, interval: .minute5, session: SessionKind.regular.rawValue),
            Bar(timestamp: jul5.easternDate(hour: 9, minute: 45), open: 83.60, high: 86.40, low: 83.50, close: 86.10, volume: 40_000, interval: .minute5, session: SessionKind.regular.rawValue)
        ]

        // Cutoff at 9:40 AM ET (`upTo` includes 9:30 and 9:35 bars only, excluding 9:40 and 9:45).
        let statsAt940 = try #require(
            BarStatistics.dayStats(
                bars: intraday,
                tradeDate: jul5,
                upTo: jul5.easternDate(hour: 9, minute: 40),
                previousClose: prevClose,
                regularHoursOnly: true
            )
        )
        #expect(statsAt940.open == 83.00)
        #expect(statsAt940.high == 85.50)
        #expect(statsAt940.low == 82.80)
        #expect(statsAt940.close == 85.00)
        #expect(statsAt940.volume == 30_000)
        // VWAP = (10,000 * 83.50 + 20,000 * 84.50) / 30,000 = 2,525,000 / 30,000 = 84.17
        #expect(statsAt940.vwap == 84.17)
        #expect(statsAt940.change == 3.00)
        #expect(statsAt940.changePercent == 3.66)

        // Live quote ticking higher (`86.80`) updates close and high when `upTo == nil`.
        let liveQuote = Quote(
            symbol: "ZZTA",
            last: 86.80,
            open: 83.00,
            high: 86.80,
            low: 82.80,
            previousClose: prevClose,
            volume: 95_000,
            lastTradeTimestamp: jul5.easternDate(hour: 9, minute: 51)
        )
        let statsLive = try #require(
            BarStatistics.dayStats(bars: intraday, tradeDate: jul5, quote: liveQuote, regularHoursOnly: true)
        )
        #expect(statsLive.open == 83.00)
        #expect(statsLive.high == 86.80)
        #expect(statsLive.low == 82.80)
        #expect(statsLive.close == 86.80)
        #expect(statsLive.volume == 80_000)
        #expect(statsLive.change == 4.80)

        // Sparkline into 5 points across the 4 regular bars (knots: 83.00, 84.00, 85.00, 83.60, 86.10).
        let spark5 = BarStatistics.sparkline(bars: intraday, count: 5, tradeDate: jul5, regularHoursOnly: true)
        #expect(spark5 == [83.00, 84.00, 85.00, 83.60, 86.10])

        // Volume profile by session (4 bins across Pre-market + Regular = 85,000 total shares, 5,000 in `.pre`, 80,000 in `.regular`).
        let bySession = BarStatistics.volumeProfileBySession(bars: intraday, tradeDate: jul5, bins: 4)
        #expect(bySession.count == 4)
        let preVolSum = bySession.reduce(0.0) { $0 + $1.volume(in: .pre) }
        let regVolSum = bySession.reduce(0.0) { $0 + $1.volume(in: .regular) }
        #expect(preVolSum == 5_000.0)
        #expect(regVolSum == 80_000.0)

        let preOnlyBuckets = BarStatistics.volumeProfile(
            bars: intraday,
            tradeDate: jul5,
            bins: 2,
            regularHoursOnly: false,
            sessions: [.pre]
        )
        #expect(preOnlyBuckets.reduce(0.0) { $0 + $1.size } == 5_000.0)

        // IV rank & percentile: 5 observations [0.20, 0.25, 0.30, 0.50, 0.35] -> low 0.20, high 0.50, current 0.35 -> rank 50, 3 of 5 strictly below -> percentile 60.
        let volPoints: [VolatilityPoint] = [
            VolatilityPoint(tradeDate: TradeDate(year: 2024, month: 6, day: 27), value: 0.20),
            VolatilityPoint(tradeDate: TradeDate(year: 2024, month: 6, day: 28), value: 0.25),
            VolatilityPoint(tradeDate: TradeDate(year: 2024, month: 7, day: 1), value: 0.30),
            VolatilityPoint(tradeDate: TradeDate(year: 2024, month: 7, day: 2), value: 0.50),
            VolatilityPoint(tradeDate: TradeDate(year: 2024, month: 7, day: 5), value: 0.35)
        ]
        let ivSummary = try #require(BarStatistics.ivSummary(points: volPoints))
        #expect(ivSummary.ivRank == 50)
        #expect(ivSummary.ivRankBand == .mid)
        #expect(ivSummary.ivPercentile == 60)
    }

    @Test("TradingCalendar resolves trade-date roll, holidays, half days, sessions, and replay month weeks in 2024 without sample offsets")
    func tradingCalendarInJuly2024() {
        // Wed Jul 3, 2024 is an NYSE half day (closes 1:00 PM regular / 5:00 PM after-hours).
        // Thu Jul 4, 2024 is Independence Day (closed).
        // Wed Jul 3, 2024 at 8:30 PM ET rolls across the Jul 4 holiday directly to Fri Jul 5, 2024!
        let wedEvening = TradeDate(year: 2024, month: 7, day: 3).easternDate(hour: 20, minute: 30)
        let clock = TestClock(now: wedEvening)
        let cal = TradingCalendar(schedule: .usEquities, clock: clock)

        let jul2 = TradeDate(year: 2024, month: 7, day: 2)
        let jul3 = TradeDate(year: 2024, month: 7, day: 3)
        let jul4 = TradeDate(year: 2024, month: 7, day: 4)
        let jul5 = TradeDate(year: 2024, month: 7, day: 5)

        #expect(cal.today == jul5)
        #expect(cal.currentSession == .closed)
        #expect(cal.previousTradingDay(before: jul5) == jul3)
        #expect(cal.nextTradingDay(after: jul3) == jul5)
        #expect(cal.isHalfDay(jul3))
        #expect(!cal.isTradingDay(jul4))
        #expect(cal.holidayName(on: jul4) == "Independence Day")

        let jul3Info = cal.dayInfo(for: jul3)
        #expect(jul3Info.isTradingDay)
        #expect(jul3Info.isHalfDay)
        #expect(jul3Info.closeMinuteET == 780)
        #expect(jul3Info.extendedCloseMinuteET == 1_020)
        #expect(jul3Info.startsAt == EasternWallTime(calendarDate: jul2, minuteOfDay: 1_200))
        #expect(jul3Info.startsLabel == "Tue 8:00 PM")
        #expect(jul3Info.sessions.map(\.session) == [.early, .overnight, .pre, .regular, .after])
        #expect(jul3Info.sessions.first(where: { $0.session == .regular })?.timeRangeText == "9:30 AM \u{2013} 1:00 PM")

        // Advance clock into Fri Jul 5 regular session (11:15 AM ET).
        clock.setNow(jul5.easternDate(hour: 11, minute: 15))
        #expect(cal.today == jul5)
        #expect(cal.currentSession == .regular)

        let pnlMap: [TradeDate: Double] = [
            jul2: 420.50,
            jul3: -185.00,
            jul5: 910.25,
            // Future trading day Jul 8 must never expose a P&L figure on the calendar.
            TradeDate(year: 2024, month: 7, day: 8): 9_999.00
        ]
        let weeks = cal.replayCalendar(year: 2024, month: 7, dayPnLByDate: pnlMap)
        let flat = weeks.flatMap { $0 }
        let cellJul3 = flat.first { $0.tradeDate == jul3 }
        let cellJul4 = flat.first { $0.tradeDate == jul4 }
        let cellJul5 = flat.first { $0.tradeDate == jul5 }
        let cellJul8 = flat.first { $0.tradeDate == TradeDate(year: 2024, month: 7, day: 8) }

        #expect(cellJul3?.isHalfDay == true)
        #expect(cellJul3?.dayPnL == -185.00)
        #expect(cellJul4?.isTradingDay == false)
        #expect(cellJul4?.holidayName == "Independence Day")
        #expect(cellJul4?.dayPnL == nil)
        #expect(cellJul5?.isToday == true)
        #expect(cellJul5?.dayPnL == 910.25)
        #expect(cellJul8?.isFuture == true)
        #expect(cellJul8?.dayPnL == nil)
    }

    @Test("PastAccount reconstructs positions, closed-position day P&L, realized P&L, and net liquidation on a synthetic 2024 market and marks uncovered days unknown rather than empty")
    func pastAccountOnSynthetic2024MarketAndUnknownDays() throws {
        // Synthetic account `DU7000000` across 3 trading days in May 2024:
        // - Wed May 8, 2024: UNKNOWN (never answered by Gateway or statement -> must be `.unknownTradeDate`, NOT empty!).
        // - Thu May 9, 2024: KNOWN (0 trades on May 9, holding 200 ZZTA @ 50.00 and 100 QXON @ 80.00).
        //   - May 8 close: ZZTA = 52.00, QXON = 78.00 (NetLiq at May 8 close with $20,000 cash = 20,000 + 10,400 + 7,800 = 38,200.00).
        //   - May 9 close: ZZTA = 55.00, QXON = 82.00 (NetLiq = 20,000 + 11,000 + 8,200 = 39,200.00; DayPnL = +600 + 400 = +1,000.00).
        // - Fri May 10, 2024 (today, `now` = 2:00 PM ET): KNOWN. Commissions leave the cash and are part of IB's average cost:
        //   - 10:00 AM: Sold ALL 100 QXON @ 85.00 (comm $1.00, realized = 100*(85 - 80) - 1 = +499.00; cash 20,000 + 8,500 - 1 = 28,499).
        //   - 11:30 AM: Bought 100 ZZTA @ 58.00 (comm $1.00; 300 @ (10,000 + 5,800 + 1)/300 = 52.67; cash 22,698).
        //   - 1:00 PM: Sold 2 contracts MVRK May 17 30 P @ 1.50 (comm $1.20, average 1.494; cash 22,996.80).
        //   - 2:00 PM (`now`): ZZTA = 60.00 (18,000), MVRK Put = 1.20 (-240) -> NetLiq = 40,756.80.
        //     Today's DayPnL at 2:00 PM, the movement of prices without the 3.20 of commissions:
        //       - QXON (closed at 10 AM!): 0*px - 100*82.00 - (-100*85.00) = +300.00
        //       - ZZTA: 300*60.00 - 200*55.00 - 100*58.00 = 18,000 - 11,000 - 5,800 = +1,200.00
        //       - MVRK Put: -200*1.20 - 0 - (-200*1.50) = -240 + 300 = +60.00
        //       Total DayPnL = +1,560.00 (39,200.00 + 1,560.00 - 3.20 = 40,756.80).

        let may7 = TradeDate(year: 2024, month: 5, day: 7)
        let may8 = TradeDate(year: 2024, month: 5, day: 8)
        let may9 = TradeDate(year: 2024, month: 5, day: 9)
        let may10 = TradeDate(year: 2024, month: 5, day: 10)
        let now = may10.easternDate(hour: 14, minute: 0)

        let zzta = try Contract.stock("ZZTA", conId: 9_100_001, name: "Zeta Industrial Corp", primaryExchange: "NYSE")
        let qxon = try Contract.stock("QXON", conId: 9_100_002, name: "Qaxon Energy Inc", primaryExchange: "NASDAQ")
        let mvrkPut = try Contract.option(underlying: "MVRK", expiry: "20240517", strike: 30.0, right: .put, multiplier: 100, conId: 9_100_003)

        let positionsNow: [Position] = [
            try Position(
                id: "ZZTA",
                accountId: "DU7000000",
                contract: zzta,
                quantity: 300,
                averagePrice: 52.67,
                marketPrice: 60.00,
                previousClose: 55.00,
                dayPnL: 1_200.00,
                unrealizedPnL: 2_199.00
            ),
            try Position(
                id: "MVRK-P30",
                accountId: "DU7000000",
                contract: mvrkPut,
                quantity: -2,
                averagePrice: 1.494,
                marketPrice: 1.20,
                previousClose: 1.40,
                dayPnL: 60.00,
                unrealizedPnL: 58.80
            )
        ]

        let accountNow = try AccountFigures(
            accountId: "DU7000000",
            netLiquidation: 40_756.80,
            dayPnL: 1_560.00,
            unrealizedPnL: 2_257.80,
            realizedPnL: 499.00,
            excessLiquidity: 30_000.00,
            buyingPower: 120_000.00,
            initialMargin: 10_760.00,
            maintenanceMargin: 9_000.00,
            cash: 22_996.80,
            stockMarketValue: 18_000.00,
            optionMarketValue: -240.00,
            equityWithLoan: 40_756.80,
            availableFunds: 30_000.00,
            leverage: 0.45,
            dayTradesRemaining: 3
        )

        let fills: [OrderExecution] = [
            try OrderExecution(
                id: "z-1",
                execId: "exec-z-1",
                orderId: 701,
                accountId: "DU7000000",
                contract: qxon,
                side: .sell,
                quantity: 100,
                price: 85.00,
                venue: "NASDAQ",
                timestamp: may10.easternDate(hour: 10, minute: 0),
                session: SessionKind.regular.rawValue,
                commission: 1.00,
                realizedPnL: 499.00,
                source: .ibGateway
            ),
            try OrderExecution(
                id: "z-2",
                execId: "exec-z-2",
                orderId: 702,
                accountId: "DU7000000",
                contract: zzta,
                side: .buy,
                quantity: 100,
                price: 58.00,
                venue: "NYSE",
                timestamp: may10.easternDate(hour: 11, minute: 30),
                session: SessionKind.regular.rawValue,
                commission: 1.00,
                realizedPnL: nil,
                source: .ibGateway
            ),
            try OrderExecution(
                id: "z-3",
                execId: "exec-z-3",
                orderId: 703,
                accountId: "DU7000000",
                contract: mvrkPut,
                side: .sell,
                quantity: 2,
                price: 1.50,
                venue: "CBOE",
                timestamp: may10.easternDate(hour: 13, minute: 0),
                session: SessionKind.regular.rawValue,
                commission: 1.20,
                realizedPnL: nil,
                source: .ibGateway
            )
        ]

        let priceTable: [String: [(Date, Double)]] = [
            zzta.id: [
                (may7.easternDate(hour: 16, minute: 0), 50.00),
                (may8.easternDate(hour: 16, minute: 0), 52.00),
                (may9.easternDate(hour: 12, minute: 0), 54.00),
                (may9.easternDate(hour: 16, minute: 0), 55.00),
                (may10.easternDate(hour: 9, minute: 45), 56.00),
                (may10.easternDate(hour: 12, minute: 0), 59.00),
                (now, 60.00)
            ],
            qxon.id: [
                (may7.easternDate(hour: 16, minute: 0), 79.00),
                (may8.easternDate(hour: 16, minute: 0), 78.00),
                (may9.easternDate(hour: 12, minute: 0), 81.00),
                (may9.easternDate(hour: 16, minute: 0), 82.00),
                (may10.easternDate(hour: 9, minute: 45), 84.00),
                (may10.easternDate(hour: 12, minute: 0), 86.00),
                (now, 87.00)
            ],
            mvrkPut.id: [
                (may8.easternDate(hour: 16, minute: 0), 1.60),
                (may9.easternDate(hour: 16, minute: 0), 1.40),
                (may10.easternDate(hour: 12, minute: 0), 1.45),
                (now, 1.20)
            ]
        ]

        func lookupPrice(_ contract: Contract, _ instant: Date) -> Double? {
            guard let series = priceTable[contract.id] else { return nil }
            var best: Double?
            for (t, px) in series where t <= instant {
                best = px
            }
            return best
        }

        // Only May 9 and May 10 are known; May 8 has NO record in the ledger.
        let past = PastAccount(
            accountNow: accountNow,
            positionsNow: positionsNow,
            executions: fills,
            knownTradeDates: [may9, may10],
            now: now
        )

        #expect(past.reachableKnownTradeDates == [may9, may10])
        #expect(past.isTradeDateKnown(may10))
        #expect(past.isTradeDateKnown(may9))
        #expect(!past.isTradeDateKnown(may8))
        #expect(!past.isTradeDateKnown(may7))

        // 1. At `now` (Fri May 10, 2:00 PM): preserves closed QXON's +300.00 in account dayPnL (+1,560.00) and NetLiq (40,756.80).
        let snapNow = try #require(past.snapshot(at: now, priceAt: lookupPrice))
        #expect(snapNow.account.netLiquidation == 40_756.80)
        #expect(snapNow.account.dayPnL == 1_560.00)
        #expect(snapNow.account.realizedPnL == 499.00)
        #expect(snapNow.account.unrealizedPnL == 2_257.80)
        #expect(snapNow.account.cashBalance == 22_996.80)
        #expect(snapNow.positions.count == 2)
        #expect(snapNow.contractIdsWithUnknownCost.isEmpty)

        // Noon: QXON is sold, ZZTA is bought (300 x 59), the put is not there yet.
        let snapNoon = try #require(past.snapshot(at: may10.easternDate(hour: 12, minute: 0), priceAt: lookupPrice))
        #expect(snapNoon.positions.map(\.contract.id) == [zzta.id])
        #expect(snapNoon.positions[0].averagePrice == 52.67)
        #expect(snapNoon.account.netLiquidation == 40_398.00) // 22,698 + 17,700
        #expect(snapNoon.account.dayPnL == 1_200.00) // 39,200 + 1,200 - 2 = 40,398
        #expect(snapNoon.account.realizedPnL == 499.00)

        // 2. Earlier today BEFORE the 10:00 AM full close of QXON (`9:45 AM`, ZZTA=56, QXON=84, MVRK not opened yet):
        //    QXON MUST reappear with 100 shares @ 80.00 recovered from its closing fill's realizedPnL + commission!
        let snap945 = try #require(past.snapshot(at: may10.easternDate(hour: 9, minute: 45), priceAt: lookupPrice))
        #expect(snap945.positions.count == 2)
        let qxonAt945 = try #require(snap945.positions.first { $0.contract.id == qxon.id })
        #expect(qxonAt945.quantity == 100)
        #expect(qxonAt945.averagePrice == 80.00)
        #expect(qxonAt945.marketPrice == 84.00)
        #expect(qxonAt945.dayPnL == 200.00) // 100 * (84 - 82)
        #expect(qxonAt945.unrealizedPnL == 400.00) // 100 * (84 - 80)

        let zztaAt945 = try #require(snap945.positions.first { $0.contract.id == zzta.id })
        #expect(zztaAt945.quantity == 200)
        #expect(zztaAt945.averagePrice == 50.00)
        #expect(zztaAt945.dayPnL == 200.00) // 200 * (56 - 55)
        #expect(snap945.account.dayPnL == 400.00)
        #expect(snap945.account.realizedPnL == 0.00)
        #expect(snap945.account.netLiquidation == 39_600.00) // 39,200 + 400

        // 3. Thu May 9 (known 0-fill day!) at 4:00 PM close:
        let snapMay9 = try #require(past.snapshot(at: may9.easternDate(hour: 16, minute: 0), priceAt: lookupPrice))
        #expect(snapMay9.positions.count == 2)
        #expect(snapMay9.account.netLiquidation == 39_200.00)
        #expect(snapMay9.account.dayPnL == 1_000.00)
        #expect(snapMay9.account.realizedPnL == 0.00)

        // 4. Wed May 8 (unanswered day without fills in ledger): MUST be `.unknownTradeDate(may8)` (`nil`), NOT empty!
        let evalMay8 = past.evaluate(at: may8.easternDate(hour: 16, minute: 0), priceAt: lookupPrice)
        #expect(evalMay8 == .unknownTradeDate(may8))
        #expect(past.accountAt(may8.easternDate(hour: 16, minute: 0), priceAt: lookupPrice) == nil)
        #expect(past.positionsAt(may8.easternDate(hour: 16, minute: 0), priceAt: lookupPrice) == nil)
        #expect(past.dayPnL(on: may8, priceAt: lookupPrice) == nil)

        // 5. Gap protection: even if May 7 were in `knownTradeDates`, crossing unknown May 8 makes May 7 unreachable/unknown too.
        let gappedPast = PastAccount(
            accountNow: accountNow,
            positionsNow: positionsNow,
            executions: fills,
            knownTradeDates: [may7, may9, may10],
            now: now
        )
        #expect(!gappedPast.isTradeDateKnown(may7))
        #expect(gappedPast.accountAt(may7.easternDate(hour: 16, minute: 0), priceAt: lookupPrice) == nil)
    }

    // MARK: - Undoing Fills: Commissions, Shorts, Reversals, Missing Reports

    private static let may10 = TradeDate(year: 2024, month: 5, day: 10)

    private func account(_ netLiquidation: Double) throws -> AccountFigures {
        try AccountFigures(
            accountId: "DU7000000", netLiquidation: netLiquidation, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0,
            excessLiquidity: 0, buyingPower: 0, initialMargin: 0, maintenanceMargin: 0, cash: netLiquidation,
            stockMarketValue: 0, optionMarketValue: 0, equityWithLoan: netLiquidation, availableFunds: 0,
            leverage: 0, dayTradesRemaining: 3
        )
    }

    private func fill(
        _ id: String, _ contract: Contract, _ side: OrderSide, _ quantity: Int, at price: Double,
        hour: Int, commission: Double, realized: Double? = nil, account: String = "DU7000000"
    ) throws -> OrderExecution {
        try OrderExecution(
            id: id, execId: id, orderId: 1, accountId: account, contract: contract, side: side, quantity: quantity,
            price: price, venue: "NYSE", timestamp: Self.may10.easternDate(hour: hour, minute: 0),
            session: SessionKind.regular.rawValue, commission: commission, realizedPnL: realized, source: .ibGateway
        )
    }

    private func held(_ contract: Contract, _ quantity: Int, average: Double, mark: Double, account: String = "DU7000000") throws -> Position {
        try Position(
            id: contract.symbol, accountId: account, contract: contract, quantity: quantity, averagePrice: average,
            marketPrice: mark, previousClose: mark, dayPnL: 0, unrealizedPnL: 0
        )
    }

    @Test("A short built in two fills keeps IB's average after commissions, and a position of another account does not count")
    func shortAverageAndOtherAccounts() throws {
        let put = try Contract.option(underlying: "MVRK", expiry: "20240517", strike: 30.0, right: .put, multiplier: 100, conId: 9_100_003)
        let other = try Contract.stock("QXON", conId: 9_100_002, name: "Qaxon Energy Inc", primaryExchange: "NASDAQ")
        // 1.50 and 1.40 a share, 0.60 of commission each: proceeds 290.00 - 1.20, average 1.444. Cash 10,288.80, value -300 at 1.50.
        let past = PastAccount(
            accountNow: try account(9_988.80),
            positionsNow: [try held(put, -2, average: 1.444, mark: 1.50), try held(other, 500, average: 1, mark: 100, account: "DU7000001")],
            executions: [
                try fill("s1", put, .sell, 1, at: 1.50, hour: 10, commission: 0.60),
                try fill("s2", put, .sell, 1, at: 1.40, hour: 12, commission: 0.60),
                try fill("o1", other, .buy, 500, at: 1, hour: 12, commission: 1, account: "DU7000001")
            ],
            knownTradeDates: [Self.may10],
            now: Self.may10.easternDate(hour: 14, minute: 0)
        )
        let between = try #require(past.snapshot(at: Self.may10.easternDate(hour: 11, minute: 0)) { _, _ in 1.45 })
        #expect(between.positions.count == 1)
        #expect(between.positions.first?.quantity == -1)
        #expect(between.positions.first?.averagePrice == 1.494)
        #expect(between.account.cashBalance == 10_149.40)
        #expect(between.account.netLiquidation == 10_004.40)
        let before = try #require(past.snapshot(at: Self.may10.easternDate(hour: 9, minute: 45)) { _, _ in 1.45 })
        #expect(before.positions.isEmpty)
        #expect(before.account.netLiquidation == 10_000.00)
    }

    @Test("A fill that turns a long into a short gives back the long at its cost")
    func reversalThroughFlat() throws {
        let zzta = try Contract.stock("ZZTA", conId: 9_100_001, name: "Zeta Industrial Corp", primaryExchange: "NYSE")
        // 100 at 10.00, then 150 sold at 12.00 for 1.50: realized 200 - 1.00, short 50 at 11.99.
        let past = PastAccount(
            accountNow: try account(10_198.50),
            positionsNow: [try held(zzta, -50, average: 11.99, mark: 12.00)],
            executions: [try fill("r1", zzta, .sell, 150, at: 12.00, hour: 11, commission: 1.50, realized: 199.00)],
            knownTradeDates: [Self.may10],
            now: Self.may10.easternDate(hour: 14, minute: 0)
        )
        let before = try #require(past.snapshot(at: Self.may10.easternDate(hour: 10, minute: 0)) { _, _ in 10.00 })
        #expect(before.positions.first?.quantity == 100)
        #expect(before.positions.first?.averagePrice == 10.00)
        #expect(before.account.netLiquidation == 10_000.00)
        #expect(before.account.realizedPnL == 0)
        #expect(past.accountAt(Self.may10.easternDate(hour: 12, minute: 0), priceAt: { _, _ in 12.00 })?.realizedPnL == 199.00)
    }

    @Test("Without a realized P&L in the report: worked out while the average is known, said to be unknown when it is not")
    func missingRealizedPnL() throws {
        let zzta = try Contract.stock("ZZTA", conId: 9_100_001, name: "Zeta Industrial Corp", primaryExchange: "NYSE")
        func past(_ positions: [Position], _ fill: OrderExecution) throws -> PastAccount {
            PastAccount(
                accountNow: try account(10_000), positionsNow: positions, executions: [fill],
                knownTradeDates: [Self.may10], now: Self.may10.easternDate(hour: 14, minute: 0)
            )
        }
        let noon = Self.may10.easternDate(hour: 12, minute: 0)
        let ten = Self.may10.easternDate(hour: 10, minute: 0)

        // 40 of 100 sold at 12.00: the average of the 60 that stayed is the average of all.
        let part = try past(
            [try held(zzta, 60, average: 10.00, mark: 12.00)],
            try fill("p1", zzta, .sell, 40, at: 12.00, hour: 11, commission: 1.00)
        )
        let partNoon = try #require(part.snapshot(at: noon) { _, _ in 12.00 })
        #expect(partNoon.account.realizedPnL == 79.00)
        #expect(partNoon.positions.first?.realizedPnL == 79.00)
        #expect(partNoon.contractIdsWithUnknownCost.isEmpty)

        // All sold: nothing says what they had cost.
        let all = try past([], try fill("p2", zzta, .sell, 100, at: 12.00, hour: 11, commission: 1.00))
        let allTen = try #require(all.snapshot(at: ten) { _, _ in 11.00 })
        #expect(allTen.positions.first?.quantity == 100)
        #expect(allTen.contractIdsWithUnknownCost == [zzta.id])
        #expect(allTen.account.netLiquidation == 9_901.00) // 10,000 - 1,200 + 1 in cash, 1,100 in shares
        #expect(try #require(all.snapshot(at: noon) { _, _ in 12.00 }).contractIdsWithUnknownCost == [zzta.id])
    }

    @Test("On the weekend the coming Monday needs no answer; a missing price is named, not taken as zero")
    func weekendAndMissingPrices() throws {
        let zzta = try Contract.stock("ZZTA", conId: 9_100_001, name: "Zeta Industrial Corp", primaryExchange: "NYSE")
        let saturday = TradeDate(year: 2024, month: 5, day: 11).easternDate(hour: 11, minute: 0)
        let monday = TradeDate(year: 2024, month: 5, day: 13)
        func past(at now: Date) throws -> PastAccount {
            PastAccount(
                accountNow: try account(10_000), positionsNow: [try held(zzta, 100, average: 10, mark: 12)],
                executions: [], knownTradeDates: [Self.may10], now: now
            )
        }
        #expect(try past(at: saturday).isTradeDateKnown(Self.may10))
        #expect(try past(at: saturday).reachableKnownTradeDates == [Self.may10, monday])
        #expect(try !past(at: monday.easternDate(hour: 10, minute: 0)).isTradeDateKnown(Self.may10))

        let evaluation = try past(at: saturday).evaluate(at: Self.may10.easternDate(hour: 12, minute: 0)) { _, _ in nil }
        #expect(evaluation == .missingPrices([zzta]))
        #expect(evaluation.snapshot == nil)
        #expect(evaluation.isKnownTradeDate)
    }

    // MARK: - Nothing From After the Moment, Nothing From Another Session

    private func bar(
        _ date: TradeDate, _ hour: Int, _ minute: Int, _ open: Double, _ close: Double,
        _ interval: BarInterval = .minute5, _ session: SessionKind = .regular, volume: Int = 1_000
    ) -> Bar {
        Bar(
            timestamp: date.easternDate(hour: hour, minute: minute), open: open, high: max(open, close) + 0.5,
            low: min(open, close) - 0.5, close: close, volume: volume, interval: interval, session: session.rawValue
        )
    }

    @Test("Up to a moment only bars count that had ended: not the running one, and a daily bar not before its close")
    func nothingFromAfterTheMoment() throws {
        let day = Self.may10
        let thu = TradeDate(year: 2024, month: 5, day: 9)
        let wed = TradeDate(year: 2024, month: 5, day: 8)
        let bars = [bar(day, 9, 30, 10, 11), bar(day, 9, 35, 11, 20)]
        let at937 = day.easternDate(hour: 9, minute: 37)
        #expect(BarStatistics.dayStats(bars: bars, tradeDate: day, upTo: at937)?.close == 11)
        #expect(BarStatistics.dayStats(bars: bars, tradeDate: day, upTo: at937)?.high == 11.5)
        #expect(BarStatistics.sparkline(bars: bars, count: 2, tradeDate: day, upTo: at937) == [10, 11])
        #expect(BarStatistics.volumeProfile(bars: bars, tradeDate: day, bins: 4, upTo: at937).reduce(0) { $0 + $1.size } == 1_000)
        #expect(BarStatistics.price(at: at937, in: bars) == 11)
        #expect(BarStatistics.price(at: day.easternDate(hour: 9, minute: 30), in: bars) == 10)
        #expect(BarStatistics.price(at: day.easternDate(hour: 9, minute: 40), in: bars) == 20)
        #expect(BarStatistics.price(at: day.easternDate(hour: 9, minute: 29), in: bars) == nil)

        let daily = [bar(thu, 0, 0, 8, 9, .day1), bar(day, 0, 0, 10, 20, .day1)]
        #expect(BarStatistics.dayStats(bars: daily, tradeDate: day, upTo: at937) == nil)
        #expect(BarStatistics.dayStats(bars: daily, tradeDate: day, upTo: day.easternDate(hour: 16, minute: 0))?.change == 11)
        #expect(BarStatistics.price(at: day.easternDate(hour: 8, minute: 0), in: daily) == 9)
        #expect(BarStatistics.price(at: at937, in: daily) == 10)

        // An hour bar that the opening bell of the next one cuts short had ended by then.
        let hours = [bar(day, 9, 30, 10, 11, .hour1), bar(day, 10, 0, 11, 12, .hour1)]
        #expect(BarStatistics.dayStats(bars: hours, tradeDate: day, upTo: day.easternDate(hour: 10, minute: 0))?.close == 11)

        // The close of two days before is not "the previous close".
        #expect(BarStatistics.dayStats(bars: [bar(wed, 15, 55, 5, 6), bars[0]], tradeDate: day)?.previousClose == nil)
    }

    @Test("A quote moves the regular day only with a trade of that regular session, and no missing figure is made up")
    func quoteBelongsToItsSession() throws {
        let day = Self.may10
        let thu = TradeDate(year: 2024, month: 5, day: 9)
        let bars = [bar(day, 15, 50, 10, 11), bar(day, 15, 55, 11, 12)]
        func quote(_ last: Double, at time: Date?) -> Quote {
            Quote(symbol: "ZZTA", last: last, previousClose: 9, lastTradeTimestamp: time)
        }
        let evening = quote(15, at: day.easternDate(hour: 18, minute: 0))
        let regular = BarStatistics.dayStats(bars: bars, tradeDate: day, quote: evening)
        #expect(regular?.close == 12)
        #expect(regular?.high == 12.5)
        #expect(regular?.previousClose == 9)
        #expect(BarStatistics.sparkline(bars: bars, count: 3, tradeDate: day, quote: evening) == [10, 11, 12])
        #expect(BarStatistics.dayStats(bars: bars, tradeDate: day, quote: evening, regularHoursOnly: false)?.close == 15)

        // Older than the last bar, of another day, or without a time while a certain day is asked for: not used.
        #expect(BarStatistics.dayStats(bars: bars, tradeDate: day, quote: quote(15, at: day.easternDate(hour: 15, minute: 51)))?.close == 12)
        #expect(BarStatistics.dayStats(bars: bars, tradeDate: day, quote: quote(15, at: thu.easternDate(hour: 15, minute: 51)))?.previousClose == nil)
        #expect(BarStatistics.dayStats(bars: bars, tradeDate: day, quote: quote(15, at: nil))?.close == 12)
        #expect(BarStatistics.dayStats(bars: bars, quote: quote(15, at: nil))?.close == 15)

        // Known at the moment asked for.
        let at1558 = day.easternDate(hour: 15, minute: 58)
        #expect(BarStatistics.dayStats(bars: bars, tradeDate: day, upTo: at1558, quote: quote(13, at: day.easternDate(hour: 15, minute: 57)))?.close == 13)
        #expect(BarStatistics.dayStats(bars: bars, tradeDate: day, upTo: at1558, quote: evening)?.close == 11)

        // No bars, and a quote without open, high and low: no day.
        #expect(BarStatistics.dayStats(bars: [], tradeDate: day, quote: quote(13, at: at1558)) == nil)
        // No other day, no average; one value, no rank.
        #expect(BarStatistics.averageVolume(dailyBars: [bar(day, 0, 0, 10, 11, .day1)], excludingTradeDate: day) == nil)
        #expect(BarStatistics.ivSummary(values: [0.3]) == nil)
    }
}
