import Foundation
import KeelDomain

/// The moment of the sample day for tests that do not care about the moment: Friday, December 4, 2026, 1:52 PM ET.
/// Until `A22` these were default values of the domain itself, where a forgotten clock went unseen. The app cannot reach them.
public enum SampleDay {
    public static let now = TestClock.canonicalNow
    public static let tradeDate = TradeDate.canonicalMockToday
    public static let minuteET = 832
}

extension BlackScholes {
    public static func timeToExpiryYears(dte: Int, regularCloseMinuteET: Int = 960) -> Double {
        timeToExpiryYears(dte: dte, currentMinuteET: SampleDay.minuteET, regularCloseMinuteET: regularCloseMinuteET)
    }
}

extension StrategyCalculator {
    public static func evaluate(legs: [StrategyLeg], spot: Double, iv: Double, dte: Int) -> StrategySummary {
        evaluate(legs: legs, spot: spot, iv: iv, dte: dte, currentMinuteET: SampleDay.minuteET)
    }

    public static func evaluate(legs: [StrategyLeg], spot: Double, iv: Double, dte: Double) -> StrategySummary {
        evaluate(legs: legs, spot: spot, iv: iv, dte: dte, currentMinuteET: SampleDay.minuteET)
    }

    public static func payoff(
        legs: [StrategyLeg], spot: Double, iv: Double, dte: Double,
        lowPrice: Double? = nil, highPrice: Double? = nil, sampleCount: Int = 80
    ) -> [PayoffPoint] {
        payoff(
            legs: legs, spot: spot, iv: iv, dte: dte, currentMinuteET: SampleDay.minuteET,
            lowPrice: lowPrice, highPrice: highPrice, sampleCount: sampleCount
        )
    }

    public static func templates(
        symbol: String, spot: Double, iv: Double, dte: Double,
        expiryId: String = "20261218", strikeStep: Double? = nil, heldShares: Int = 0
    ) -> [StrategyTemplate] {
        templates(
            symbol: symbol, spot: spot, iv: iv, dte: dte, currentMinuteET: SampleDay.minuteET,
            expiryId: expiryId, strikeStep: strikeStep, heldShares: heldShares
        )
    }
}

extension WhatIfEngine {
    public static func evaluate(
        movePercent: Double = -5.0, rows: [PositionRow], account: AccountFigures, focusUnderlyingSymbol: String? = nil,
        ivShiftPoints: Double = 0.0, daysElapsed: Double = 0.0
    ) -> StressScenario {
        evaluate(
            movePercent: movePercent, rows: rows, account: account, focusUnderlyingSymbol: focusUnderlyingSymbol,
            ivShiftPoints: ivShiftPoints, daysElapsed: daysElapsed, currentMinuteET: SampleDay.minuteET
        )
    }
}

extension PortfolioCalculator {
    public static func positionRows(
        positions: [Position], quotesBySymbol: [String: Quote], optionQuotesByContractId: [String: Quote] = [:],
        account: AccountFigures? = nil, netLiquidationOverride: Double? = nil, workingOrders: [Order] = [],
        todaysFills: [OrderExecution]? = nil, betasBySymbol: [String: Double] = [:], dailyBarsBySymbol: [String: [Bar]] = [:],
        usesStoredValuation: Bool = false
    ) -> [PositionRow] {
        positionRows(
            positions: positions, quotesBySymbol: quotesBySymbol, optionQuotesByContractId: optionQuotesByContractId,
            account: account, netLiquidationOverride: netLiquidationOverride, workingOrders: workingOrders,
            todaysFills: todaysFills, betasBySymbol: betasBySymbol, dailyBarsBySymbol: dailyBarsBySymbol,
            referenceTradeDate: SampleDay.tradeDate, usesStoredValuation: usesStoredValuation
        )
    }

    public static func closePlan(
        for position: Position, closeQuantity: Int? = nil, workingOrders: [Order], quote: Quote? = nil,
        accountNetLiquidation: Double? = nil, accountMode: AccountMode = .paper
    ) -> PositionClosePlan {
        closePlan(
            for: position, closeQuantity: closeQuantity, workingOrders: workingOrders, quote: quote,
            accountNetLiquidation: accountNetLiquidation, accountMode: accountMode, now: SampleDay.now
        )
    }
}

extension OptionRiskEvaluator {
    public static func evaluate(
        positions: [Position], quotesBySymbol: [String: Quote], optionQuotesByContractId: [String: Quote] = [:],
        account: AccountFigures? = nil, thresholds: RiskEvaluationThresholds = .standard
    ) -> [RiskAlert] {
        evaluate(
            positions: positions, quotesBySymbol: quotesBySymbol, optionQuotesByContractId: optionQuotesByContractId,
            account: account, referenceTradeDate: SampleDay.tradeDate, thresholds: thresholds
        )
    }
}

extension AlertSubjectContext {
    public init(
        subject: AlertSubject, quote: Quote? = nil, optionQuote: Quote? = nil, position: Position? = nil,
        workingStopPrice: Double? = nil, account: AccountFigures? = nil, dailyBars: [Bar] = [], fiveMinuteBars: [Bar] = [],
        oneMinuteBars: [Bar] = [], optionDaysToExpiry: Int? = nil, optionExpiryLabel: String? = nil,
        newsProviders: [String] = ["BRFG", "DJNL", "BRFUPDN"], schedule: SessionSchedule? = nil
    ) {
        self.init(
            subject: subject, quote: quote, optionQuote: optionQuote, position: position, workingStopPrice: workingStopPrice,
            account: account, dailyBars: dailyBars, fiveMinuteBars: fiveMinuteBars, oneMinuteBars: oneMinuteBars,
            optionDaysToExpiry: optionDaysToExpiry, optionExpiryLabel: optionExpiryLabel, newsProviders: newsProviders,
            currentTradeDate: SampleDay.tradeDate, schedule: schedule
        )
    }
}

extension OrderDescriptionContext {
    public init(quote: Quote? = nil, schedule: SessionSchedule? = nil, comboName: String? = nil) {
        self.init(quote: quote, now: SampleDay.now, schedule: schedule, comboName: comboName)
    }
}

extension OrderDescriber {
    public static func sentence(_ order: Order) -> String { sentence(order, context: .init()) }
    public static func sentence(_ draft: OrderDraft) -> String { sentence(draft, context: .init()) }
    public static func describe(_ order: Order) -> OrderDescription { describe(order, context: .init()) }
    public static func describe(_ draft: OrderDraft) -> OrderDescription { describe(draft, context: .init()) }

    public static func reviewRows(_ draft: OrderDraft, rule: PriceIncrementRule? = nil) -> [ReviewDetailRow] {
        reviewRows(draft, context: .init(), rule: rule)
    }

    public static func reviewRows(_ order: Order, rule: PriceIncrementRule? = nil) -> [ReviewDetailRow] {
        reviewRows(order, context: .init(), rule: rule)
    }

    public static func auctionTiming(for entryId: OrderMenuEntryId, schedule: SessionSchedule = .usEquities) -> OrderAuctionTiming? {
        auctionTiming(for: entryId, now: SampleDay.now, schedule: schedule)
    }
}

extension TicketCalculator {
    public static func evaluate(
        _ draft: OrderDraft, quote: Quote?, account: AccountFigures, rule: PriceIncrementRule? = nil
    ) -> TicketMetrics {
        evaluate(draft, quote: quote, account: account, rule: rule, now: SampleDay.now)
    }

    public static func evaluate(
        _ draft: OrderDraft, quote: Quote?, account: AccountFigures, rule: PriceIncrementRule? = nil,
        position: Position?, context: OrderValidationContext = .init(), schedule: SessionSchedule? = nil
    ) -> TicketMetrics {
        evaluate(
            draft, quote: quote, account: account, rule: rule, position: position, context: context,
            now: SampleDay.now, schedule: schedule
        )
    }

    public static func estimateWhatIf(
        _ draft: OrderDraft, quote: Quote?, account: AccountFigures, rule: PriceIncrementRule? = nil, position: Position? = nil
    ) -> LocalWhatIfEstimate {
        estimateWhatIf(draft, quote: quote, account: account, rule: rule, position: position, now: SampleDay.now)
    }
}

extension OrderCommandParser {
    public static func parse(
        _ text: String, universe: [Contract], quotes: [String: Quote], account: AccountFigures
    ) -> ParsedCommand {
        parse(text, universe: universe, quotes: quotes, account: account, now: SampleDay.now)
    }

    public static func parse(
        _ text: String, universe: [Contract], quotes: [String: Quote], account: AccountFigures, positions: [Position],
        schedule: SessionSchedule = .usEquities
    ) -> ParsedCommand {
        parse(
            text, universe: universe, quotes: quotes, account: account, positions: positions, now: SampleDay.now, schedule: schedule
        )
    }
}

extension OptionExpirySummary {
    public static func make(
        tradeDate: TradeDate, spot: Double, impliedVolatility: Double, earnings: EarningsEstimate? = nil
    ) -> OptionExpirySummary {
        make(
            tradeDate: tradeDate, referenceDate: SampleDay.tradeDate, spot: spot, impliedVolatility: impliedVolatility,
            currentMinuteET: SampleDay.minuteET, earnings: earnings
        )
    }
}

extension OptionChain {
    public static func buildModelChain(
        for contract: Contract, expiryDate: TradeDate, spot: Double, impliedVolatility: Double, historicalIVs: [Double] = [],
        strikeStep: Double? = nil, heldQuantitiesByStrikeRight: [String: Int] = [:], workingOrderKeys: Set<String> = [],
        adjustedNonStandardStrikes: Set<Double> = [], omitOutermostStrikeGreeks: Bool = false
    ) -> OptionChain? {
        buildModelChain(
            for: contract, expiryDate: expiryDate, referenceDate: SampleDay.tradeDate, spot: spot,
            impliedVolatility: impliedVolatility, historicalIVs: historicalIVs, strikeStep: strikeStep,
            heldQuantitiesByStrikeRight: heldQuantitiesByStrikeRight, workingOrderKeys: workingOrderKeys,
            adjustedNonStandardStrikes: adjustedNonStandardStrikes, omitOutermostStrikeGreeks: omitOutermostStrikeGreeks,
            currentMinuteET: SampleDay.minuteET
        )
    }
}
