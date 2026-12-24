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

    public init(code: Int?, text: String, suggestedHoursChoices: [TradingHoursChoice] = []) {
        self.code = code
        self.text = text
        self.suggestedHoursChoices = suggestedHoursChoices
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
    /// Estimated buying power remaining after the order.
    public let buyingPowerAfter: Double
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
    /// Estimated commission in USD.
    public let estimatedCommission: Double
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

    public init(
        shares: Int,
        price: Double,
        notional: Double,
        percentOfNetLiquidation: Double,
        positionAfter: ProjectedPosition,
        buyingPowerAfter: Double,
        protectiveStopPrice: Double?,
        riskDollars: Double?,
        rewardDollars: Double?,
        rMultiple: Double?,
        distanceToStopPercent: Double?,
        estimatedCommission: Double,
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
        self.estimatedCommission = estimatedCommission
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
        } else if (draft.hasBracket || draft.sizeMode == .riskDollars),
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
        let afterQty = held + Decimal(buy ? rest : -rest)
        let afterAvg: Double
        if afterQty == 0 {
            afterAvg = 0.0
        } else if let position, held != 0, (afterQty > 0) == (held > 0) {
            let absAfter = abs(Double(afterQty))
            let absHeld = abs(Double(held))
            if absAfter > absHeld {
                let weighted = (position.averagePrice * absHeld + refPrice * Double(rest)) / absAfter
                afterAvg = round4(weighted)
            } else {
                afterAvg = round4(position.averagePrice)
            }
        } else {
            afterAvg = round4(refPrice)
        }

        // Buying power & estimated commission.
        let buyingPowerAfter: Double
        let estCommission: Double
        if isIndex {
            buyingPowerAfter = account.buyingPower
            estCommission = 0.0
        } else if isOption || isCombo {
            // Buying back what is short takes no buying power: its margin comes free, how much of it IBKR says in its preview.
            let bought = buy && isOption ? max(0, rest - max(0, -held).wholeShares) : (buy ? rest : 0)
            buyingPowerAfter = round2(account.buyingPower - Double(bought) * Double(multiplier) * abs(refPrice))
            let optionContracts: Double
            let stockShares: Int
            if isCombo {
                optionContracts = max(
                    1.0,
                    draft.comboLegs.reduce(0.0) { acc, leg in
                        acc + (leg.contract?.kind == .stock ? 0.0 : Double(leg.ratio) * Double(units))
                    }
                )
                stockShares = draft.comboLegs.reduce(0) { acc, leg in
                    guard leg.contract?.kind == .stock else { return acc }
                    return Int(clamping: Int64(acc) + Int64(leg.ratio) * Int64(units))
                }
            } else {
                optionContracts = Double(units)
                stockShares = 0
            }
            let optComm = optionCommission(contracts: Int(optionContracts)).low
            let stkComm = (stockShares > 0 && (quote?.last ?? 0) > 0)
                ? stockTieredCommission(shares: stockShares, price: quote?.last ?? 0)
                : 0.0
            estCommission = units > 0 ? round2(optComm + stkComm) : 0.0
        } else {
            let mgnDelta = stockInitialMarginChange(
                contract: draft.contract,
                side: draft.side,
                heldQuantity: held,
                orderQuantity: rest,
                price: refPrice
            )
            buyingPowerAfter = round2(account.buyingPower - 4.0 * mgnDelta)
            estCommission = (units > 0 && refPrice > 0) ? stockTieredCommission(shares: units, price: refPrice) : 0.0
        }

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
        if !isIndex && buyingPowerAfter < 0, !account.missing.contains(.buyingPower) {
            appendProblem(insufficientBuyingPowerMessage)
        }

        let riskUsd = protectiveStop.map { round2(unitMultiplier * abs(refPrice - $0)) }
        let rewardUsd = bracketTarget.map { round2(unitMultiplier * abs($0 - refPrice)) }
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

            if levels.menuEntryId == .limit, let limit = levels.limit,
               let text = throughTheMarketText(side: draft.side, limit: limit, quote: quote) {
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
            for rw in reviewTypeWarnings where !rw.mustTick && rw.id.hasPrefix("W") && rw.id != "W10" {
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

        return TicketMetrics(
            shares: units,
            price: refPrice,
            notional: notional,
            percentOfNetLiquidation: pctNetLiq,
            positionAfter: ProjectedPosition(quantity: afterQty, averagePrice: afterAvg),
            buyingPowerAfter: buyingPowerAfter,
            protectiveStopPrice: protectiveStop,
            riskDollars: riskUsd,
            rewardDollars: rewardUsd,
            rMultiple: rMultiple,
            distanceToStopPercent: distanceToStopPct,
            estimatedCommission: estCommission,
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
        let commMin: Double
        let commMax: Double

        if draft.isOption || draft.isCombo {
            initDelta = (draft.side == .buy) ? metrics.notional : round2(metrics.notional * 0.25)
            maintDelta = round2(initDelta * 0.8)
            let optionContracts: Double
            let stockShares: Int
            if draft.isCombo {
                optionContracts = max(
                    1.0,
                    draft.comboLegs.reduce(0.0) { acc, leg in
                        acc + (leg.contract?.kind == .stock ? 0.0 : Double(leg.ratio) * Double(qty))
                    }
                )
                stockShares = draft.comboLegs.reduce(0) { acc, leg in
                    guard leg.contract?.kind == .stock else { return acc }
                    return Int(clamping: Int64(acc) + Int64(leg.ratio) * Int64(qty))
                }
            } else {
                optionContracts = Double(qty)
                stockShares = 0
            }
            let stkCommMin = (stockShares > 0 && (quote?.last ?? 0) > 0)
                ? stockTieredCommission(shares: stockShares, price: quote?.last ?? 0)
                : 0.0
            let stkCommMax = stockShares > 0 ? stkCommMin + Double(stockShares) * 0.003 : 0.0
            let optComm = optionCommission(contracts: qty > 0 ? Int(optionContracts) : 0)
            commMin = qty > 0 ? round2(optComm.low + stkCommMin) : 0.0
            commMax = qty > 0 ? round2(optComm.high + stkCommMax) : 0.0
        } else {
            initDelta = round2(
                stockInitialMarginChange(
                    contract: draft.contract,
                    side: draft.side,
                    heldQuantity: held,
                    orderQuantity: qty,
                    price: px
                )
            )
            maintDelta = round2(initDelta * 0.8)
            commMin = (qty > 0 && px > 0) ? stockTieredCommission(shares: qty, price: px) : 0.0
            commMax = qty > 0 ? round2(commMin + Double(qty) * 0.003) : 0.0
        }

        let initAfter = round2(account.initialMargin + initDelta)
        let maintAfter = round2(account.maintenanceMargin + maintDelta)
        let ewlAfter = round2(account.equityWithLoan - commMax)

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
            commissionMin: commMin,
            commissionMax: commMax,
            warningText: warningText,
            refusal: nil,
            isKeelEstimate: true
        )
    }

    // MARK: - Prices Against the Market

    /// The words for a limit that lies more than 3 % through the market; nil for every other limit.
    static func throughTheMarketText(side: OrderSide, limit: Double, quote: Quote?) -> String? {
        guard let near = side == .buy ? quote?.ask : quote?.bid, near > 0 else { return nil }
        let through = side == .buy ? limit / near - 1.0 : 1.0 - limit / near
        guard through > 0.03 else { return nil }
        let share = KeelFormat.decimal(through * 100.0, decimals: 1)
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

    public static func stockTieredCommission(shares: Int, price: Double) -> Double {
        guard shares > 0, price > 0 else { return 0.0 }
        let perShare = max(Double(shares) * 0.0035, 0.35)
        let capOnePct = 0.01 * Double(shares) * price
        return round2(min(perShare, capOnePct))
    }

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
            return "Midpoint now \(KeelFormat.decimal(mid, decimals: 3))."
        case .trailingStop, .trailingStopLimit:
            guard let start = levels.start else { return "" }
            let motion = buy ? "falls with the price and never rises." : "rises with the price and never falls."
            var line = "Stop now \(KeelFormat.price(start, isOption: draft.isOption)); it \(motion)"
            if entryId == .trailingStopLimit, let lim = levels.limit {
                let delta = KeelFormat.priceDistance(abs(lim - start))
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
