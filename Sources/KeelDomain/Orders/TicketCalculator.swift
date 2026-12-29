import Foundation

/// Computed prices and field-level validation problems for any of the 18 order-menu types (`ORDER-WINDOW-TYPES.md` §2.1 & §2.2).
public struct OrderLevels: Sendable, Hashable, Codable {
    public let menuEntryId: OrderMenuEntryId?
    /// Reference price per share used to compute notional, sizing, and margin (`ORDER-WINDOW-TYPES.md` §2.2).
    public let referencePrice: Double
    public let limit: Double?
    public let stop: Double?
    public let trigger: Double?
    public let start: Double?
    public let trailDollarAmount: Double?
    public let midpoint: Double?
    public let peg: Double?
    public let base: Double?
    public let cap: Double?
    public let priceIncrement: Double
    public let fieldProblems: [OrderFieldProblem]

    public init(
        menuEntryId: OrderMenuEntryId?,
        referencePrice: Double,
        limit: Double? = nil,
        stop: Double? = nil,
        trigger: Double? = nil,
        start: Double? = nil,
        trailDollarAmount: Double? = nil,
        midpoint: Double? = nil,
        peg: Double? = nil,
        base: Double? = nil,
        cap: Double? = nil,
        priceIncrement: Double = 0.01,
        fieldProblems: [OrderFieldProblem] = []
    ) {
        self.menuEntryId = menuEntryId
        self.referencePrice = referencePrice
        self.limit = limit
        self.stop = stop
        self.trigger = trigger
        self.start = start
        self.trailDollarAmount = trailDollarAmount
        self.midpoint = midpoint
        self.peg = peg
        self.base = base
        self.cap = cap
        self.priceIncrement = priceIncrement
        self.fieldProblems = fieldProblems
    }
}

/// Severity level of an inline ticket or command diagnostic.
public enum OrderDiagnosticLevel: String, Sendable, Hashable, Codable, CaseIterable {
    case info
    case warning = "warn"
    case block
}

/// Inline ticket warning or note shown in the order form's footer.
public struct TicketDiagnostic: Sendable, Hashable, Codable {
    public let level: OrderDiagnosticLevel
    public let text: String

    public init(level: OrderDiagnosticLevel, text: String) {
        self.level = level
        self.text = text
    }
}

/// Projected position quantity and average cost per share if the order fills in full.
public struct ProjectedPosition: Sendable, Hashable, Codable {
    public let quantity: Decimal
    public let averagePrice: Double

    public init(quantity: Decimal, averagePrice: Double) {
        self.quantity = quantity
        self.averagePrice = averagePrice
    }
}

/// Refusal simulated or anticipated on a `whatIf` preview (e.g. `10378` on 24/7 or read-only index block).
public struct OrderPreviewRefusal: Sendable, Hashable, Codable {
    public let code: Int?
    public let text: String
    public let suggestedHoursChoices: [TradingHoursChoice]
    /// The size IBKR would take, when it named one with its refusal.
    public let suggestedSize: Double?

    public init(code: Int?, text: String, suggestedHoursChoices: [TradingHoursChoice] = [], suggestedSize: Double? = nil) {
        self.code = code
        self.text = text
        self.suggestedHoursChoices = suggestedHoursChoices
        self.suggestedSize = suggestedSize
    }
}

/// Local Keel margin & commission estimate (`Keel estimate`), also used as fallback on error `360` for `BAG` combos.
public struct LocalWhatIfEstimate: Sendable, Hashable, Codable {
    public let initMarginBefore: Double
    public let initMarginChange: Double
    public let initMarginAfter: Double
    public let maintMarginBefore: Double
    public let maintMarginChange: Double
    public let maintMarginAfter: Double
    public let equityWithLoanBefore: Double
    public let equityWithLoanAfter: Double
    public let commissionMin: Double
    public let commissionMax: Double
    public let warningText: String
    public let refusal: OrderPreviewRefusal?
    public let isKeelEstimate: Bool

    public init(
        initMarginBefore: Double,
        initMarginChange: Double,
        initMarginAfter: Double,
        maintMarginBefore: Double,
        maintMarginChange: Double,
        maintMarginAfter: Double,
        equityWithLoanBefore: Double,
        equityWithLoanAfter: Double,
        commissionMin: Double,
        commissionMax: Double,
        warningText: String,
        refusal: OrderPreviewRefusal?,
        isKeelEstimate: Bool = true
    ) {
        self.initMarginBefore = initMarginBefore
        self.initMarginChange = initMarginChange
        self.initMarginAfter = initMarginAfter
        self.maintMarginBefore = maintMarginBefore
        self.maintMarginChange = maintMarginChange
        self.maintMarginAfter = maintMarginAfter
        self.equityWithLoanBefore = equityWithLoanBefore
        self.equityWithLoanAfter = equityWithLoanAfter
        self.commissionMin = commissionMin
        self.commissionMax = commissionMax
        self.warningText = warningText
        self.refusal = refusal
        self.isKeelEstimate = isKeelEstimate
    }
}

/// Complete ticket evaluation metrics returned by `TicketCalculator.evaluate` (`ORDER-WINDOW-TYPES.md` §2 & §11.2).
public struct TicketMetrics: Sendable, Hashable, Codable {
    /// Whole shares (for stocks/ETFs) or whole contracts (for options/combos).
    public let shares: Int
    /// Reference price per share used to work out notional and sizing (`ORDER-WINDOW-TYPES.md` §2.2).
    public let price: Double
    /// Total USD notional (`shares * multiplier * abs(price)`).
    public let notional: Double
    /// Notional as a percentage of `account.netLiquidation`.
    public let percentOfNetLiquidation: Double
    /// Resulting position quantity and average per-share cost after a full fill.
    public let positionAfter: ProjectedPosition
    /// Keel's estimate of the buying power after the order; `nil` when nothing is known that it could be reckoned from.
    public let buyingPowerAfter: Double?
    /// Protective stop price (attached bracket or risk-sizing stop; `nil` when none).
    public let protectiveStopPrice: Double?
    /// Dollar loss if price hits `protectiveStopPrice`.
    public let riskDollars: Double?
    /// Dollar gain if price reaches `bracketTargetPrice`.
    public let rewardDollars: Double?
    /// Reward-to-risk ratio (`rewardDollars / riskDollars`) when both stop and target exist.
    public let rMultiple: Double?
    /// Signed percentage distance from `price` to `protectiveStopPrice`.
    public let distanceToStopPercent: Double?
    /// Keel's estimate of the commission in USD.
    public let commission: CommissionRange
    /// True when `problems` is empty.
    public let isValid: Bool
    /// Blocking problems preventing `Review…`.
    public let problems: [String]
    /// Field-tagged problems (`F1`–`F8` and `qty`).
    public let fieldProblems: [OrderFieldProblem]
    /// Non-blocking inline warnings and info notes.
    public let warnings: [TicketDiagnostic]
    /// Resolved `TradingHoursChoice`.
    public let resolvedHours: TradingHoursChoice
    /// Derived `OrderMenuEntryId` (`MKT+OPG` / `LMT+OPG` included).
    public let menuEntryId: OrderMenuEntryId?
    /// Detailed price levels for chart lines, pegs, and review rows.
    public let levels: OrderLevels
    /// Full combination & inert-matrix check result.
    public let validation: OrderCheckResult
    /// Plain-English line shown immediately below the form's price fields (`ORDER-WINDOW-TYPES.md` §2.2).
    public let fieldSummaryLine: String
    /// What a stock order changes in the initial margin with what it can still fill: the same figure that the buying power is reckoned with.
    public internal(set) var marginChange: Double = 0

    public init(
        shares: Int,
        price: Double,
        notional: Double,
        percentOfNetLiquidation: Double,
        positionAfter: ProjectedPosition,
        buyingPowerAfter: Double?,
        protectiveStopPrice: Double?,
        riskDollars: Double?,
        rewardDollars: Double?,
        rMultiple: Double?,
        distanceToStopPercent: Double?,
        commission: CommissionRange,
        isValid: Bool,
        problems: [String],
        fieldProblems: [OrderFieldProblem],
        warnings: [TicketDiagnostic],
        resolvedHours: TradingHoursChoice,
        menuEntryId: OrderMenuEntryId?,
        levels: OrderLevels,
        validation: OrderCheckResult,
        fieldSummaryLine: String
    ) {
        self.shares = shares
        self.price = price
        self.notional = notional
        self.percentOfNetLiquidation = percentOfNetLiquidation
        self.positionAfter = positionAfter
        self.buyingPowerAfter = buyingPowerAfter
        self.protectiveStopPrice = protectiveStopPrice
        self.riskDollars = riskDollars
        self.rewardDollars = rewardDollars
        self.rMultiple = rMultiple
        self.distanceToStopPercent = distanceToStopPercent
        self.commission = commission
        self.isValid = isValid
        self.problems = problems
        self.fieldProblems = fieldProblems
        self.warnings = warnings
        self.resolvedHours = resolvedHours
        self.menuEntryId = menuEntryId
        self.levels = levels
        self.validation = validation
        self.fieldSummaryLine = fieldSummaryLine
    }
}

/// Pure synchronous ticket math, increment snapping, sizing (`shares`/`$`/`Risk $`), and field-level validation (`ORDER-WINDOW-TYPES.md` §2).
public enum TicketCalculator: Sendable {
    public static let stopWrongSideMessage = "The stop is on the wrong side of the entry."
    public static let targetWrongSideMessage = "The target is on the wrong side of the entry."
    public static let riskSizingNeedsStopMessage = "Risk sizing needs a stop away from the entry."
    public static let zeroQuantityMessage = "Quantity is zero."
    public static let optionMinimumContractsMessage = "Enter a quantity of at least one contract."
    public static let insufficientBuyingPowerMessage = "Not enough buying power for this size."
    public static let marketOrderNotice = "Market order: it fills at whatever price is there."
    public static let marketRegularSessionBlock = "Market orders only fill in the regular session: use a limit order."

    /// Evaluation of an order without a held position at `now` (`PLAN.md` T03).
    public static func evaluate(
        _ draft: OrderDraft,
        quote: Quote?,
        account: AccountFigures,
        rule: PriceIncrementRule? = nil,
        now: Date
    ) -> TicketMetrics {
        evaluate(
            draft,
            quote: quote,
            account: account,
            rule: rule,
            position: nil,
            context: .init(),
            now: now,
            schedule: nil
        )
    }

    /// Why a closing order would do more than close: it is larger than the position, on its other side, or opens a new one with an
    /// attached stop or target. Nil for every other order.
    public static func closingProblem(of draft: OrderDraft, units: Int, held: Decimal) -> String? {
        guard draft.isClosingPosition, !draft.isCombo else { return nil }
        let name = OrderDescriber.shortName(of: draft.contract)
        guard held != 0, (draft.side == .sell) == (held > 0) else {
            return "The \(name) position has changed: this order would not close it."
        }
        if let text = OrderDescriber.lessThanOneShareText(held: held, contract: draft.contract) { return text }
        if Decimal(units) > abs(held) {
            return "You \(held > 0 ? "hold" : "are short") \(KeelFormat.quantity(abs(held))) \(name): a closing order cannot be larger."
        }
        return draft.hasBracket ? "A closing order takes no stop and target." : nil
    }

    /// Extended evaluation entry point accepting current held `position`, `OrderValidationContext`, `now`, and custom `SessionSchedule`.
    public static func evaluate(
        _ draft: OrderDraft,
        quote: Quote?,
        account: AccountFigures,
        rule: PriceIncrementRule? = nil,
        position: Position?,
        context: OrderValidationContext = .init(),
        now: Date,
        schedule: SessionSchedule? = nil,
        filled: Int = 0
    ) -> TicketMetrics {
        let isIndex = !draft.contract.isTradable
        let isOption = draft.isOption
        let isCombo = draft.isCombo
        let buy = draft.side == .buy

        let resolvedSchedule = schedule ?? context.schedule ?? SessionSchedule.schedule(for: draft.contract)
        let effectiveContext: OrderValidationContext
        if context.schedule == nil {
            effectiveContext = OrderValidationContext(
                serverVersion: context.serverVersion,
                supportedOrderTypes: context.supportedOrderTypes,
                symbolSupportsEarly: context.symbolSupportsEarly,
                isWorkingOrder: context.isWorkingOrder,
                ineligibilityReason: context.ineligibilityReason,
                schedule: resolvedSchedule,
                optionHasExtendedHours: context.optionHasExtendedHours
            )
        } else {
            effectiveContext = context
        }

        let validation = OrderValidator.check(draft, context: effectiveContext)
        let levels = Self.levels(for: draft, quote: quote, rule: rule)
        let refPrice = levels.referencePrice

        var fieldProblems = levels.fieldProblems
        var problems: [String] = []

        func appendProblem(_ text: String) {
            guard !text.isEmpty, !problems.contains(text) else { return }
            problems.append(text)
        }

        if isIndex {
            appendProblem(OrderValidator.indexNotTradableReason)
        }

        for fp in fieldProblems where fp.field != "sym" {
            appendProblem(fp.text)
        }

        // Protective stop & target (stocks/ETFs only; trailing types are themselves exits).
        let isTrailingOrder = (levels.menuEntryId?.entry.group == .trailing)
        let protectiveStop: Double?
        if isTrailingOrder || isOption || isCombo {
            protectiveStop = nil
        } else if draft.hasBracket,
                  let bs = draft.bracketStopPrice,
                  OrderPriceGrid.isBoundedFinite(bs),
                  bs > 0 {
            protectiveStop = bs
        } else {
            protectiveStop = nil
        }

        let bracketTarget: Double?
        if !isTrailingOrder,
           !isOption,
           !isCombo,
           draft.hasBracket,
           let bt = draft.bracketTargetPrice,
           OrderPriceGrid.isBoundedFinite(bt),
           bt > 0 {
            bracketTarget = bt
        } else {
            bracketTarget = nil
        }

        for (field, price) in [
            ("bracketStop", protectiveStop), ("bracketTarget", bracketTarget),
            ("adjustTrigger", draft.adjustableStop?.triggerPrice), ("adjustStop", draft.adjustableStop?.adjustedStopPrice)
        ] {
            guard let price, let reason = OrderPriceGrid.offStepReason(price, contract: draft.contract, rule: rule) else { continue }
            fieldProblems.append(OrderFieldProblem(field: field, text: reason))
            appendProblem(reason)
        }

        // Share / contract count across sizing modes.
        let units = draft.resolvedUnitCount(levels: levels)
        if isOption || isCombo {
            if units < 1 || draft.quantity < 1 {
                let err = OrderFieldProblem(field: "qty", text: optionMinimumContractsMessage)
                fieldProblems.append(err)
                appendProblem(err.text)
            }
        } else if units == 0 || (draft.sizeMode == .shares && draft.quantity <= 0) {
            let msg = (draft.sizeMode == .riskDollars) ? riskSizingNeedsStopMessage : zeroQuantityMessage
            fieldProblems.append(OrderFieldProblem(field: "qty", text: msg))
            appendProblem(msg)
        }

        if let displaySize = draft.displaySize {
            if displaySize < 0 {
                let err = OrderFieldProblem(field: "iceberg", text: "Show only size must be 1 or more.")
                fieldProblems.append(err)
                appendProblem(err.text)
            } else if displaySize > 0, !isCombo, units > 0, displaySize >= units {
                let unitWord = isOption ? (units == 1 ? "contract" : "contracts") : "shares"
                let msg = "Show fewer than the \(KeelFormat.integer(units)) \(unitWord) of the order."
                fieldProblems.append(OrderFieldProblem(field: "iceberg", text: msg))
                appendProblem(msg)
            }
        }

        let multiplier = isCombo ? 100 : draft.contract.multiplier
        let unitMultiplier = Double(units) * Double(multiplier)
        // What a working order has filled is in the position and in the buying power already.
        let rest = max(0, units - filled)
        let notional = round2(unitMultiplier * abs(refPrice))
        let pctNetLiq = account.netLiquidation > 0
            ? round2((notional / account.netLiquidation) * 100.0)
            : 0.0

        // Position after fill.
        let held = (position?.contract.id == draft.contract.id) ? (position?.quantity ?? 0) : 0
        let positionAfter = OrderEstimates.position(
            held: held, averagePrice: position?.averagePrice ?? 0, side: draft.side, quantity: Decimal(rest), price: refPrice
        )

        // Buying power and commission, as Keel estimates them.
        let commission = OrderEstimates.commission(for: draft, units: units, price: refPrice, stockPrice: quote?.last)
        let fundsTaken: Double
        if isIndex {
            fundsTaken = 0
        } else if isOption || isCombo {
            // Buying back what is short takes no buying power: its margin comes free, how much of it IBKR says in its preview.
            let bought = buy && isOption ? max(0, rest - max(0, -held).wholeShares) : (buy ? rest : 0)
            fundsTaken = Double(bought) * Double(multiplier) * abs(refPrice)
        } else {
            fundsTaken = OrderEstimates.stockMarginChange(
                contract: draft.contract, side: draft.side, held: held, quantity: rest, price: refPrice, account: account
            )
        }
        let buyingPowerAfter = OrderEstimates.buyingPower(of: account, taking: fundsTaken)

        if let problem = closingProblem(of: draft, units: rest, held: held) {
            if Decimal(rest) > abs(held) { fieldProblems.append(OrderFieldProblem(field: "qty", text: problem)) }
            appendProblem(problem)
        }

        // Combination & bracket direction checks.
        for vp in validation.problems {
            appendProblem(vp.text)
        }

        func appendProblem(_ text: String, in field: String) {
            if !fieldProblems.contains(where: { $0.field == field }) {
                fieldProblems.append(OrderFieldProblem(field: field, text: text))
            }
            appendProblem(text)
        }
        if let stop = protectiveStop, let text = attachedStopProblem(stop, side: draft.side, levels: levels, quote: quote) {
            appendProblem(text, in: "bracketStop")
        }
        if let target = bracketTarget, buy ? (target <= refPrice) : (target >= refPrice) {
            appendProblem(targetWrongSideMessage, in: "bracketTarget")
        }
        if !context.isWorkingOrder, levels.menuEntryId?.entry.allowsAdjustableStop == true,
           let adjustment = draft.adjustableStop, adjustment.isConfigured,
           let problem = adjustmentProblem(adjustment, side: draft.side, last: quote?.last) {
            appendProblem(problem.text, in: problem.field)
        }
        if !isIndex, !account.missing.contains(.buyingPower), buyingPowerAfter.map({ $0 < 0 }) ?? (fundsTaken > 0 && account.buyingPower <= 0) {
            appendProblem(insufficientBuyingPowerMessage)
        }

        // Behind an order that reduces a position the stop loses nothing and the target gains nothing: both open a new position.
        let opensOrAdds = !reducesPosition(side: draft.side, held: held)
        let riskUsd = opensOrAdds ? protectiveStop.map { round2(unitMultiplier * abs(refPrice - $0)) } : nil
        let rewardUsd = opensOrAdds ? bracketTarget.map { round2(unitMultiplier * abs($0 - refPrice)) } : nil
        let rMultiple: Double?
        if let r = riskUsd, let rw = rewardUsd, r > 0 {
            rMultiple = round2(rw / r)
        } else {
            rMultiple = nil
        }
        let distanceToStopPct: Double?
        if let stop = protectiveStop, refPrice > 0 {
            distanceToStopPct = round2(((stop / refPrice) - 1.0) * 100.0)
        } else {
            distanceToStopPct = nil
        }

        // Inline diagnostics (non-blocking notes & warnings, including unticked W3–W9 footer warnings per `ORDER-WINDOW-TYPES.md` §4.3 & §12 M1).
        var diagnostics: [TicketDiagnostic] = []
        if isIndex {
            diagnostics.append(TicketDiagnostic(level: .block, text: OrderValidator.indexNotTradableReason))
        } else if !isCombo {
            if !context.isWorkingOrder, let text = reenteringBracketText(of: draft, units: rest, held: held) {
                diagnostics.append(TicketDiagnostic(level: .warning, text: text))
            }
            if !isOption {
                if !buy && !draft.isClosingPosition && Decimal(rest) > max(0, held) {
                    let text = held > 0
                        ? "Sells \(KeelFormat.integer(rest)) but you hold \(KeelFormat.quantity(held)): \(KeelFormat.quantity(Decimal(rest) - held)) shares would open a short position."
                        : held < 0
                            ? OrderDescriber.addsToShortText(held: held, contract: draft.contract)
                            : "You hold no \(draft.contract.symbol): this opens a short position."
                    diagnostics.append(TicketDiagnostic(level: .warning, text: text))
                }

                let activeSession = resolvedSchedule.session(at: now)
                if levels.menuEntryId == .market {
                    if activeSession == .regular || validation.resolvedHours == .extended {
                        diagnostics.append(TicketDiagnostic(level: .info, text: marketOrderNotice))
                    }
                }
            }

            if Self.checksLimitAgainstMarket(levels.menuEntryId), let limit = levels.limit,
               let text = throughTheMarketText(side: draft.side, limit: limit, quote: quote, trigger: limitTrigger(of: levels)) {
                diagnostics.append(TicketDiagnostic(level: .warning, text: text))
            }

            let rawPct = account.netLiquidation > 0 ? ((unitMultiplier * abs(refPrice)) / account.netLiquidation) * 100.0 : 0.0
            if !isOption && rawPct > 25.0 {
                diagnostics.append(
                    TicketDiagnostic(
                        level: .warning,
                        text: "Large order: \(KeelFormat.decimal(rawPct, decimals: 1))% of net liquidation."
                    )
                )
            }

            let reviewTypeWarnings = OrderDescriber.warnings(
                draft,
                quoteAtReview: quote,
                position: position,
                context: ReviewWarningContext(priceIncrementRule: rule, now: context.isWorkingOrder ? nil : now)
            )
            // What is wrong with the time has to be ticked in the review, and is said here already.
            for rw in reviewTypeWarnings where (!rw.mustTick || rw.id == "W4" || rw.id == "W11") && rw.id.hasPrefix("W") && rw.id != "W10" {
                if !diagnostics.contains(where: { $0.text == rw.text }) {
                    diagnostics.append(TicketDiagnostic(level: .warning, text: rw.text))
                }
            }
        }

        if !draft.conditions.isEmpty {
            diagnostics.append(
                TicketDiagnostic(
                    level: .info,
                    text: "Conditional: IBKR holds the order until its conditions are met."
                )
            )
        }
        for vw in validation.warnings {
            diagnostics.append(TicketDiagnostic(level: .warning, text: vw.text))
        }

        let summaryLine = makeFieldSummaryLine(
            draft: draft,
            levels: levels,
            quote: quote,
            now: now,
            schedule: resolvedSchedule
        )

        var metrics = TicketMetrics(
            shares: units,
            price: refPrice,
            notional: notional,
            percentOfNetLiquidation: pctNetLiq,
            positionAfter: positionAfter,
            buyingPowerAfter: buyingPowerAfter,
            protectiveStopPrice: protectiveStop,
            riskDollars: riskUsd,
            rewardDollars: rewardUsd,
            rMultiple: rMultiple,
            distanceToStopPercent: distanceToStopPct,
            commission: commission,
            isValid: problems.isEmpty,
            problems: problems,
            fieldProblems: fieldProblems,
            warnings: diagnostics,
            resolvedHours: validation.resolvedHours,
            menuEntryId: levels.menuEntryId,
            levels: levels,
            validation: validation,
            fieldSummaryLine: summaryLine
        )
        metrics.marginChange = fundsTaken
        return metrics
    }

    /// Computes price levels, pegs, trailing start levels, reference price, and `F1`–`F8` field errors for `draft` (`ORDER-WINDOW-TYPES.md` §2.1 & §2.2).
    public static func levels(
        for draft: OrderDraft,
        quote: Quote?,
        rule: PriceIncrementRule? = nil
    ) -> OrderLevels {
        let buy = draft.side == .buy
        if draft.isCombo {
            let safeAnchor = (draft.limitPrice.map { OrderPriceGrid.isBoundedFinite($0) ? abs($0) : 1.0 }) ?? 1.0
            let tick = OrderPriceGrid.increment(forPrice: safeAnchor, contract: draft.contract, rule: rule)
            var probs: [OrderFieldProblem] = []
            let ref: Double
            let cleanComboLimit: Double?
            if draft.orderType == "LMT" {
                if let lmt = draft.limitPrice, OrderPriceGrid.isBoundedFinite(lmt) {
                    ref = lmt
                    cleanComboLimit = lmt
                    if let reason = OrderPriceGrid.offStepReason(abs(lmt), contract: draft.contract, rule: rule) {
                        probs.append(OrderFieldProblem(field: "limitPrice", text: reason))
                    }
                } else {
                    probs.append(OrderFieldProblem(field: "limitPrice", text: "Enter a limit price."))
                    ref = quote?.midpoint ?? quote?.last ?? 0.0
                    cleanComboLimit = nil
                }
            } else {
                ref = quote?.midpoint ?? quote?.last ?? 0.0
                cleanComboLimit = nil
            }
            return OrderLevels(
                menuEntryId: draft.orderType == "LMT" ? .limit : (draft.orderType == "MKT" ? .market : nil),
                referencePrice: ref,
                limit: cleanComboLimit,
                midpoint: quote?.midpoint,
                priceIncrement: tick,
                fieldProblems: probs
            )
        }

        let entryId = draft.menuEntryId ?? .limit
        let entry = entryId.entry
        let rawAnchor = quote?.last ?? quote?.midpoint ?? draft.limitPrice ?? draft.stopPrice ?? draft.triggerPrice ?? 1.0
        let anchorQuotePrice = (OrderPriceGrid.isBoundedFinite(rawAnchor) && rawAnchor > 0) ? rawAnchor : 1.0
        let tick = OrderPriceGrid.increment(forPrice: anchorQuotePrice, contract: draft.contract, rule: rule)

        var problems: [OrderFieldProblem] = []
        func addFieldProblem(_ field: String, _ text: String) {
            guard !problems.contains(where: { $0.field == field }) else { return }
            problems.append(OrderFieldProblem(field: field, text: text))
        }
        func checkStep(_ field: String, _ price: Double) {
            if let reason = OrderPriceGrid.offStepReason(price, contract: draft.contract, rule: rule) { addFieldProblem(field, reason) }
        }

        let last = quote?.last
        let near = buy ? (quote?.ask ?? last) : (quote?.bid ?? last)
        let mid: Double? = quote?.midpoint.map { OrderPriceGrid.cleanDecimal($0, decimals: 3) }
        let cap: Double?
        if entry.fields.contains(.priceCap), let rawCap = draft.priceCap {
            if OrderPriceGrid.isBoundedFinite(rawCap), rawCap > 0 {
                cap = rawCap
                checkStep("priceCap", rawCap)
            } else {
                cap = nil
                addFieldProblem(
                    "priceCap",
                    rawCap <= 0 ? "A price has to be above zero." : OrderPriceGrid.invalidPriceInputMessage
                )
            }
        } else {
            cap = nil
        }

        var limitVal: Double?
        if entry.fields.contains(.limitPrice) {
            if let v = draft.limitPrice, OrderPriceGrid.isBoundedFinite(v), v > 0 {
                limitVal = v
                checkStep("limitPrice", v)
            } else {
                addFieldProblem("limitPrice", "Enter a limit price.")
            }
        }

        var stopVal: Double?
        if entry.fields.contains(.stopPrice) {
            if let v = draft.stopPrice, OrderPriceGrid.isBoundedFinite(v), v > 0 {
                stopVal = v
                if let last, last > 0 {
                    if buy ? (v <= last) : (v >= last) {
                        addFieldProblem(
                            "stopPrice",
                            "A \(buy ? "buy" : "sell") stop must sit \(buy ? "above" : "below") the market (\(KeelFormat.price(last, isOption: draft.isOption))), or IBKR rejects it."
                        )
                    }
                }
                checkStep("stopPrice", v)
            } else {
                addFieldProblem("stopPrice", "Enter a stop price.")
            }
        }

        var triggerVal: Double?
        if entry.fields.contains(.triggerPrice) {
            if let v = draft.triggerPrice, OrderPriceGrid.isBoundedFinite(v), v > 0 {
                triggerVal = v
                checkStep("triggerPrice", v)
            } else {
                addFieldProblem("triggerPrice", "Enter a trigger price.")
            }
        }

        var trailAmount: Double?
        var startVal: Double?
        if entry.fields.contains(.trailing) {
            let isTrailMit = (entryId == .trailingMarketIfTouched)
            if let tr = draft.trailing, OrderPriceGrid.isBoundedFinite(tr.value), tr.value > 0 {
                switch tr.mode {
                case .percent:
                    if tr.value >= 100.0 {
                        addFieldProblem("trailing", "Enter a percentage above 0 and under 100.")
                    } else if let last, last > 0 {
                        trailAmount = round4((last * tr.value) / 100.0)
                    }
                case .amount:
                    if let last, last > 0, tr.value >= last {
                        addFieldProblem("trailing", "The trail must be smaller than the last price (\(KeelFormat.price(last, isOption: draft.isOption))).")
                    } else {
                        trailAmount = round4(tr.value)
                        checkStep("trailing", tr.value)
                    }
                }
            } else {
                addFieldProblem("trailing", "Enter a trailing amount above zero.")
            }

            // Buy TRAIL/TRAIL LIMIT sits above last (`up = true`), Sell sits below (`up = false`).
            // TRAIL MIT reverses: Buy trigger sits below last (`up = false`), Sell sits above (`up = true`).
            let sitsAboveLast = isTrailMit ? !buy : buy

            if let explicitInit = draft.initialStop, OrderPriceGrid.isBoundedFinite(explicitInit), explicitInit > 0 {
                startVal = explicitInit
                if let last, last > 0 {
                    let wrongSide = isTrailMit
                        ? (buy ? explicitInit >= last : explicitInit <= last)
                        : (buy ? explicitInit <= last : explicitInit >= last)
                    if wrongSide {
                        let msg = isTrailMit
                            ? "A \(buy ? "buy" : "sell") trigger must start \(buy ? "below" : "above") the market (\(KeelFormat.price(last, isOption: draft.isOption)))."
                            : "A \(buy ? "buy" : "sell") trailing stop must start \(buy ? "above" : "below") the market (\(KeelFormat.price(last, isOption: draft.isOption)))."
                        addFieldProblem("initialStop", msg)
                    }
                }
                checkStep("initialStop", explicitInit)
            } else if let last, last > 0, let amt = trailAmount, amt > 0 {
                let rawStart = last + (sitsAboveLast ? amt : -amt)
                startVal = OrderPriceGrid.snap(rawStart, contract: draft.contract, rule: rule)
            }

            if isTrailMit {
                triggerVal = startVal
            } else {
                stopVal = startVal
            }
        }

        if entry.fields.contains(.limitOffset) {
            if let lmtOff = draft.limitOffset, OrderPriceGrid.isBoundedFinite(lmtOff), lmtOff >= 0 {
                checkStep("limitOffset", lmtOff)
                if let stp = stopVal {
                    limitVal = OrderPriceGrid.snap(stp + (buy ? lmtOff : -lmtOff), contract: draft.contract, rule: rule)
                }
            } else {
                addFieldProblem("limitOffset", "Enter a limit offset of 0 or more.")
            }
        }

        var dollarOffset = 0.0
        var offsetValid = false
        if entry.fields.contains(.pegOffset) {
            let isPct = (entryId == .relative && draft.offsetMode == .percent)
            if let rawOff = draft.offsetValue, OrderPriceGrid.isBoundedFinite(rawOff), rawOff >= 0 {
                if isPct {
                    if rawOff > 0 && rawOff < 100.0 {
                        let refSide = buy ? (quote?.bid ?? last ?? 0) : (quote?.ask ?? last ?? 0)
                        dollarOffset = (refSide * rawOff) / 100.0
                        offsetValid = true
                    } else {
                        addFieldProblem("offset", "Enter a percentage above 0 and under 100.")
                    }
                } else {
                    dollarOffset = rawOff
                    offsetValid = true
                    checkStep("offset", rawOff)
                }
            } else {
                addFieldProblem("offset", "Enter an offset of 0 or more.")
            }
        }

        func applyCap(_ price: Double?) -> Double? {
            guard let price else { return nil }
            guard let cap else { return price }
            return buy ? min(price, cap) : max(price, cap)
        }

        var baseVal: Double?
        var pegVal: Double?
        switch entryId {
        case .relative:
            // IB `REL`: aggressive offset -> Buy = Bid + offset, Sell = Ask − offset.
            if let refQuote = buy ? quote?.bid : quote?.ask, refQuote > 0 {
                baseVal = refQuote
                if offsetValid {
                    let rawPeg = refQuote + (buy ? dollarOffset : -dollarOffset)
                    pegVal = OrderPriceGrid.snap(rawPeg, contract: draft.contract, rule: rule)
                }
            }
        case .snapToMidpoint:
            // `SNAP MID`: Buy = Midpoint − offset, Sell = Midpoint + offset.
            if let mid, mid > 0 {
                baseVal = mid
                if offsetValid {
                    let rawPeg = mid + (buy ? -dollarOffset : dollarOffset)
                    pegVal = OrderPriceGrid.snap(rawPeg, contract: draft.contract, rule: rule)
                }
            }
        case .snapToMarket:
            // `SNAP MKT`: Buy = Ask − offset, Sell = Bid + offset.
            if let farQuote = buy ? quote?.ask : quote?.bid, farQuote > 0 {
                baseVal = farQuote
                if offsetValid {
                    let rawPeg = farQuote + (buy ? -dollarOffset : dollarOffset)
                    pegVal = OrderPriceGrid.snap(rawPeg, contract: draft.contract, rule: rule)
                }
            }
        default:
            break
        }

        let candidateRef: Double?
        switch entryId {
        case .limit, .limitOnOpen, .limitOnClose, .stopLimit, .limitIfTouched:
            candidateRef = limitVal
        case .market, .marketToLimit, .marketOnOpen:
            candidateRef = near
        case .midPrice:
            candidateRef = applyCap(mid)
        case .stop:
            candidateRef = stopVal
        case .trailingStop, .trailingStopLimit, .trailingMarketIfTouched:
            candidateRef = startVal
        case .marketIfTouched:
            candidateRef = triggerVal
        case .marketOnClose:
            candidateRef = last
        case .relative:
            candidateRef = applyCap(pegVal)
        case .snapToMidpoint, .snapToMarket:
            candidateRef = pegVal
        }

        let resolvedRef: Double
        if let candidateRef, candidateRef > 0 {
            resolvedRef = candidateRef
        } else if let near, near > 0 {
            resolvedRef = near
        } else if let last, last > 0 {
            resolvedRef = last
        } else {
            resolvedRef = 0.0
        }

        return OrderLevels(
            menuEntryId: entryId,
            referencePrice: resolvedRef,
            limit: limitVal,
            stop: stopVal,
            trigger: triggerVal,
            start: startVal,
            trailDollarAmount: trailAmount,
            midpoint: mid,
            peg: pegVal,
            base: baseVal,
            cap: cap,
            priceIncrement: tick,
            fieldProblems: problems
        )
    }

    /// Computes a deterministic local `whatIf` margin & commission estimate (and surfaces `10378` on 24/7).
    public static func estimateWhatIf(
        _ draft: OrderDraft,
        quote: Quote?,
        account: AccountFigures,
        rule: PriceIncrementRule? = nil,
        position: Position? = nil,
        now: Date
    ) -> LocalWhatIfEstimate {
        if !draft.contract.isTradable {
            let reason = OrderValidator.indexNotTradableReason
            return LocalWhatIfEstimate(
                initMarginBefore: account.initialMargin,
                initMarginChange: 0,
                initMarginAfter: account.initialMargin,
                maintMarginBefore: account.maintenanceMargin,
                maintMarginChange: 0,
                maintMarginAfter: account.maintenanceMargin,
                equityWithLoanBefore: account.equityWithLoan,
                equityWithLoanAfter: account.equityWithLoan,
                commissionMin: 0,
                commissionMax: 0,
                warningText: reason,
                refusal: OrderPreviewRefusal(code: nil, text: reason, suggestedHoursChoices: [])
            )
        }

        let metrics = evaluate(
            draft,
            quote: quote,
            account: account,
            rule: rule,
            position: position,
            now: now
        )
        let qty = metrics.shares
        let px = metrics.price
        let held = (position?.contract.id == draft.contract.id) ? (position?.quantity ?? 0) : 0

        let initDelta: Double
        let maintDelta: Double

        if draft.isOption || draft.isCombo {
            initDelta = (draft.side == .buy) ? metrics.notional : round2(metrics.notional * 0.25)
            maintDelta = round2(initDelta * 0.8)
        } else {
            initDelta = round2(
                OrderEstimates.stockMarginChange(
                    contract: draft.contract, side: draft.side, held: held, quantity: qty, price: px, account: account
                )
            )
            maintDelta = round2(initDelta * 0.8)
        }

        let initAfter = round2(account.initialMargin + initDelta)
        let maintAfter = round2(account.maintenanceMargin + maintDelta)
        let ewlAfter = round2(account.equityWithLoan - metrics.commission.high)

        let warningText: String
        if initAfter > account.equityWithLoan {
            warningText = "Initial margin would exceed equity with loan: IBKR would reject this order."
        } else {
            warningText = ""
        }

        return LocalWhatIfEstimate(
            initMarginBefore: account.initialMargin,
            initMarginChange: initDelta,
            initMarginAfter: initAfter,
            maintMarginBefore: account.maintenanceMargin,
            maintMarginChange: maintDelta,
            maintMarginAfter: maintAfter,
            equityWithLoanBefore: account.equityWithLoan,
            equityWithLoanAfter: ewlAfter,
            commissionMin: metrics.commission.low,
            commissionMax: metrics.commission.high,
            warningText: warningText,
            refusal: nil,
            isKeelEstimate: true
        )
    }

    // MARK: - Prices Against the Market

    /// How far a limit lies through the market, as a share of the price it would fill at; negative while it waits.
    private static func shareThroughTheMarket(side: OrderSide, limit: Double, quote: Quote?, trigger: LimitTrigger? = nil) -> Double? {
        guard let near = whereTheLimitWorks(side: side, quote: quote, trigger: trigger)?.price else { return nil }
        return side == .buy ? limit / near - 1.0 : 1.0 - limit / near
    }

    /// Whether a limit lies more than 10 % through the market, as one with a slipped decimal point does.
    static func isFarThroughTheMarket(side: OrderSide, limit: Double, quote: Quote?, trigger: LimitTrigger? = nil) -> Bool {
        shareThroughTheMarket(side: side, limit: limit, quote: quote, trigger: trigger).map { $0 > 0.10 + 1e-9 } ?? false
    }

    /// The stop of a `STP LMT` or the trigger of a `LIT`: the limit begins to work only once the market reaches it (`A231`).
    struct LimitTrigger: Sendable, Hashable {
        let price: Double
        let isStop: Bool
    }

    static func limitTrigger(of levels: OrderLevels) -> LimitTrigger? {
        switch levels.menuEntryId {
        case .stopLimit: levels.stop.flatMap { $0 > 0 ? LimitTrigger(price: $0, isStop: true) : nil }
        case .limitIfTouched: levels.trigger.flatMap { $0 > 0 ? LimitTrigger(price: $0, isStop: false) : nil }
        default: nil
        }
    }

    /// Where the limit begins to work: the side of the market it trades against, or the stop or trigger while the market has not reached
    /// it yet. A buy stop waits for the price to rise to it and a buy if-touched for it to fall; a sell the other way round.
    private static func whereTheLimitWorks(side: OrderSide, quote: Quote?, trigger: LimitTrigger?) -> (price: Double, isTrigger: Bool)? {
        guard let near = side == .buy ? quote?.ask : quote?.bid, near > 0 else { return nil }
        guard let trigger else { return (near, false) }
        let waitsAbove = (side == .buy) == trigger.isStop
        let isReached = waitsAbove ? near >= trigger.price : near <= trigger.price
        return isReached ? (near, false) : (trigger.price, true)
    }

    /// Whether an order of this side takes from the position that is held, or closes it, instead of opening one or adding to it.
    public static func reducesPosition(side: OrderSide, held: Decimal) -> Bool {
        held != 0 && (side == .sell) == (held > 0)
    }

    /// What stop and target do behind an order that reduces a position: they trade the shares back, days later perhaps (`REH-O21`).
    static func reenteringBracketText(of draft: OrderDraft, units: Int, held: Decimal) -> String? {
        guard draft.hasBracket, !draft.isCombo, !draft.isOption, !draft.isClosingPosition, units > 0,
              draft.bracketStopPrice != nil || draft.bracketTargetPrice != nil,
              reducesPosition(side: draft.side, held: held) else { return nil }
        let count = KeelFormat.integer(units)
        return draft.side == .sell
            ? "This order sells shares you hold. The orders attached to it buy \(count) shares back when their price comes."
            : "This order buys back shares you are short. The orders attached to it sell \(count) shares again when their price comes."
    }

    /// Limit-bearing order types checked for price sanity against the market (`LMT`, `LOO`, `LOC`, `STP LMT`, `LIT`).
    static func checksLimitAgainstMarket(_ menuEntryId: OrderMenuEntryId?) -> Bool {
        switch menuEntryId {
        case .limit, .limitOnOpen, .limitOnClose, .stopLimit, .limitIfTouched:
            return true
        default:
            return false
        }
    }

    /// The words for a limit that lies more than 3 % through the market; nil for every other limit.
    static func throughTheMarketText(side: OrderSide, limit: Double, quote: Quote?, trigger: LimitTrigger? = nil) -> String? {
        guard let works = whereTheLimitWorks(side: side, quote: quote, trigger: trigger), case let near = works.price,
              let through = shareThroughTheMarket(side: side, limit: limit, quote: quote, trigger: trigger),
              through > 0.03 else { return nil }
        let share = KeelFormat.decimal(through * 100.0, decimals: 1)
        if works.isTrigger, let trigger {
            return trigger.isStop
                ? "Limit is \(share)% through the stop price (\(KeelFormat.price(near))): once the stop is reached, it fills at once."
                : "Limit is \(share)% through the trigger price (\(KeelFormat.price(near))): once the trigger is reached, it fills at once."
        }
        if quote?.feedKind.isDelayed == true {
            return "Limit is \(share)% through the delayed price (\(KeelFormat.price(near))): the live market may be elsewhere."
        }
        return "Limit is \(share)% through the market: it would fill at once near \(KeelFormat.price(near))."
    }

    /// What is wrong with a stop attached to an entry. It has to wait on its side of the price at which the entry fills: of the
    /// market for an entry that fills at once, however far through the market its limit lies, and of the trigger for one that waits.
    public static func attachedStopProblem(_ stop: Double, side: OrderSide, levels: OrderLevels, quote: Quote?) -> String? {
        let buy = side == .buy
        func isWrong(against price: Double) -> Bool { buy ? stop >= price : stop <= price }
        guard levels.referencePrice > 0 else { return nil }
        if isWrong(against: levels.referencePrice) { return stopWrongSideMessage }
        switch levels.menuEntryId {
        case .stopLimit:
            return levels.stop.map(isWrong) == true ? stopWrongSideMessage : nil
        case .limitIfTouched:
            return levels.trigger.map(isWrong) == true ? stopWrongSideMessage : nil
        case .market, .marketToLimit, .limit, .limitOnClose:
            let sides = [buy ? quote?.ask : quote?.bid, quote?.last].compactMap(\.self).filter { $0 > 0 }
            guard let near = sides.first, let market = buy ? sides.min() : sides.max() else { return nil }
            if let limit = levels.limit, buy ? limit < near : limit > near { return nil }
            guard isWrong(against: market) else { return nil }
            return buy
                ? "A sell stop must sit below the market (\(KeelFormat.price(market))), or IBKR rejects it."
                : "A buy stop must sit above the market (\(KeelFormat.price(market))), or IBKR rejects it."
        default:
            return nil
        }
    }

    /// What is wrong with a one-time stop adjustment: a price that is missing, one that the market has passed already, or a new
    /// stop that would trigger the moment it is set.
    private static func adjustmentProblem(_ adjustment: OneTimeStopAdjustment, side: OrderSide, last: Double?) -> OrderFieldProblem? {
        let buy = side == .buy
        guard let trigger = adjustment.triggerPrice, trigger > 0 else {
            return OrderFieldProblem(field: "adjustTrigger", text: "Enter the price that moves the stop.")
        }
        if let last, last > 0, buy ? trigger >= last : trigger <= last {
            return OrderFieldProblem(
                field: "adjustTrigger",
                text: "The price that moves the stop must sit \(buy ? "below" : "above") the market (\(KeelFormat.price(last)))."
            )
        }
        guard let stop = adjustment.adjustedStopPrice, stop > 0 else {
            return OrderFieldProblem(field: "adjustStop", text: "Enter the new stop price.")
        }
        if buy ? stop <= trigger : stop >= trigger {
            return OrderFieldProblem(
                field: "adjustStop",
                text: "The new stop must sit \(buy ? "above" : "below") the price that moves it (\(KeelFormat.price(trigger)))."
            )
        }
        return nil
    }

    // MARK: - Internal Math Helpers

    public static let optionCommissionPerContract: (low: Double, high: Double) = (0.65, 1.10)

    /// What IBKR takes for an option order, all legs together: 0.65 to 1.10 a contract, and at least 1.00 for the order.
    public static func optionCommission(contracts: Int) -> (low: Double, high: Double) {
        guard contracts > 0 else { return (0, 0) }
        let rate = optionCommissionPerContract
        return (max(1.0, round2(rate.low * Double(contracts))), round2(rate.high * Double(contracts)))
    }

    /// What IBKR's tiered plan takes for shares, without the fees of exchange and SEC. An order asks `OrderEstimates`, which covers
    /// both plans; the simulated market charges this.
    public static func stockTieredCommission(shares: Int, price: Double) -> Double {
        guard shares > 0, price > 0 else { return 0.0 }
        let perShare = max(Double(shares) * 0.0035, 0.35)
        let capOnePct = 0.01 * Double(shares) * price
        return round2(min(perShare, capOnePct))
    }

    /// The change of the initial margin at Keel's own rates in a margin account. An order asks `OrderEstimates.stockMarginChange`,
    /// which knows a cash account too.
    public static func stockInitialMarginChange(
        contract: Contract,
        side: OrderSide,
        heldQuantity: Decimal,
        orderQuantity: Int,
        price: Double
    ) -> Double {
        let rate: Double
        if contract.symbol == "TSLA" {
            rate = 0.40
        } else if contract.kind == .etf {
            rate = 0.15
        } else {
            rate = 0.25
        }
        let nextQty = heldQuantity + Decimal(side == .buy ? orderQuantity : -orderQuantity)
        return rate * Double(abs(nextQty) - abs(heldQuantity)) * price
    }

    private static func makeFieldSummaryLine(
        draft: OrderDraft,
        levels: OrderLevels,
        quote: Quote?,
        now: Date,
        schedule: SessionSchedule
    ) -> String {
        guard let entryId = levels.menuEntryId else { return "" }
        let buy = draft.side == .buy
        let near = buy ? quote?.ask : quote?.bid
        let sideWord = buy ? "ask" : "bid"
        let offText: String
        if let rawOff = draft.offsetValue {
            if entryId == .relative && draft.offsetMode == .percent {
                offText = "\(KeelFormat.decimal(rawOff, decimals: 2)) %"
            } else {
                offText = KeelFormat.priceDistance(rawOff)
            }
        } else {
            offText = "0.00"
        }

        switch entryId {
        case .market:
            guard let near else { return "" }
            return "Fills at the market: about \(KeelFormat.price(near, isOption: draft.isOption)) now (the \(sideWord))."
        case .marketToLimit:
            guard let near else { return "" }
            return "Fills at about \(KeelFormat.price(near, isOption: draft.isOption)) now (the \(sideWord)); what is left waits as a limit at its first price."
        case .midPrice:
            guard let mid = levels.midpoint else { return "" }
            return "Midpoint now \(KeelFormat.price(mid, isOption: draft.isOption))."
        case .trailingStop, .trailingStopLimit:
            guard let start = levels.start else { return "" }
            let motion = buy ? "falls with the price and never rises." : "rises with the price and never falls."
            var line = "Stop now \(KeelFormat.price(start, isOption: draft.isOption)); it \(motion)"
            if entryId == .trailingStopLimit, let lim = levels.limit {
                let delta = KeelFormat.priceDistance(abs(lim - start), near: lim)
                let dir = buy ? "over" : "under"
                line += " Then a limit at \(KeelFormat.price(lim, isOption: draft.isOption)) (\(delta) \(dir) the stop)."
            }
            return line
        case .trailingMarketIfTouched:
            guard let start = levels.start else { return "" }
            let motion = buy ? "rises with the price and never falls." : "falls with the price and never rises."
            return "Trigger now \(KeelFormat.price(start, isOption: draft.isOption)); it \(motion)"
        case .marketOnOpen, .limitOnOpen:
            guard let auction = OrderDescriber.auctionTiming(for: entryId, now: now, schedule: schedule) else {
                return ""
            }
            return "Fills in the opening auction at \(auction.timeLabel) ET on \(auction.dayLabel)."
        case .marketOnClose, .limitOnClose:
            guard let auction = OrderDescriber.auctionTiming(for: entryId, now: now, schedule: schedule) else {
                return ""
            }
            let suffix = auction.isToday ? "today." : "on \(auction.dayLabel)."
            return "Fills in the closing auction at \(auction.timeLabel) ET \(suffix)"
        case .relative:
            guard let peg = levels.peg else { return "" }
            let pegSideWord = buy ? "bid" : "ask"
            var line = "Price now \(KeelFormat.price(peg, isOption: draft.isOption)): the \(buy ? "bid plus" : "ask less") \(offText). It moves with the \(pegSideWord)."
            if let cap = levels.cap, (buy ? cap < peg : cap > peg) {
                line += " Capped at \(KeelFormat.price(cap, isOption: draft.isOption))."
            }
            return line
        case .snapToMidpoint:
            guard let peg = levels.peg else { return "" }
            return "Set at about \(KeelFormat.price(peg, isOption: draft.isOption)) if IB received it now (midpoint \(buy ? "less" : "plus") \(offText))."
        case .snapToMarket:
            guard let peg = levels.peg else { return "" }
            return "Set at about \(KeelFormat.price(peg, isOption: draft.isOption)) if IB received it now (the \(sideWord) \(buy ? "less" : "plus") \(offText))."
        default:
            return ""
        }
    }

    internal static func round2(_ value: Double) -> Double {
        OrderPriceGrid.cleanDecimal(value, decimals: 2)
    }

    internal static func round4(_ value: Double) -> Double {
        OrderPriceGrid.cleanDecimal(value, decimals: 4)
    }
}
