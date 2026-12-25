import Foundation

// MARK: - Risk Alert Categories, Thresholds, and Model

/// Category of an automatic position-derived portfolio or option risk alert (`PLAN.md` T05, `FEATURE-SPEC.md` §1, §6, `notifications.js`).
public enum RiskAlertKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// Short option in the money or within `assignmentMaxOtmPercent` (`< 5%` OTM) of the strike (`id: "as-<posId>"`).
    case assignment
    /// Option approaching expiration (`<= 14` DTE for short options, `<= 7` DTE for long options; `id: "ex-<posId>"`).
    case expiration
    /// Option near expiration (`<= 2` DTE) with the underlying pinned within `<= 1.0%` of the strike (`id: "pin-<posId>"`).
    case pinRisk
    /// Single position exceeding `25%` of account net liquidation (`id: "cc-<posId>"`).
    case concentration
}

/// Configurable thresholds for `OptionRiskEvaluator` (defaulting to canonical `notifications.js` & `FEATURE-SPEC.md` §1/§6 rules).
public struct RiskEvaluationThresholds: Sendable, Hashable, Codable {
    /// Short options strictly below this OTM percentage (`< 5.0%`, including all ITM `< 0%` contracts) emit an `.assignment` risk alert (`notifications.js` line 65).
    public let assignmentMaxOtmPercent: Double
    /// Short options strictly below this OTM percentage (`< 3.0%`, including all ITM `< 0%` contracts) mark `.assignment` urgent, turning the bell badge red (`FEATURE-SPEC.md` §1, `notifications.js` line 65).
    public let assignmentUrgentMaxOtmPercent: Double
    /// Optional absolute per-share delta floor (e.g. `0.40`) that also triggers `.assignment` on short options even if OTM >= `assignmentMaxOtmPercent` (`ALERT-CONDITIONS.md` line 50).
    public let assignmentMinAbsDelta: Double?
    /// Short options with `daysToExpiry <= shortExpirationMaxDTE` (`14` days) emit an `.expiration` risk alert (`notifications.js` line 67).
    public let shortExpirationMaxDTE: Int
    /// Long options with `daysToExpiry <= longExpirationMaxDTE` (`7` days) emit an `.expiration` risk alert (`ALERT-CONDITIONS.md` line 50, `FEATURE-SPEC.md` §7).
    public let longExpirationMaxDTE: Int
    /// Expiration phrasing threshold (`1...thisWeekMaxDTE` reads `"within <thisWeekMaxDTE> days"`, `0` reads `"today"`, else `"in <dte> days"`).
    public let thisWeekMaxDTE: Int
    /// Options with `daysToExpiry <= pinRiskMaxDTE` (`2` days) and strike distance `<= pinRiskMaxDistancePercent` (`1.0%`) emit a `.pinRisk` alert (`PLAN.md` T05).
    public let pinRiskMaxDTE: Int
    public let pinRiskMaxDistancePercent: Double
    /// Positions with `abs(marketValue) / netLiquidation > concentrationMaxNetLiqFraction` (`0.25` = `25%`) emit a `.concentration` alert (`notifications.js` line 70).
    public let concentrationMaxNetLiqFraction: Double

    public init(
        assignmentMaxOtmPercent: Double = 5.0,
        assignmentUrgentMaxOtmPercent: Double = 3.0,
        assignmentMinAbsDelta: Double? = nil,
        shortExpirationMaxDTE: Int = 14,
        longExpirationMaxDTE: Int = 7,
        thisWeekMaxDTE: Int = 5,
        pinRiskMaxDTE: Int = 2,
        pinRiskMaxDistancePercent: Double = 1.0,
        concentrationMaxNetLiqFraction: Double = 0.25
    ) {
        self.assignmentMaxOtmPercent = assignmentMaxOtmPercent
        self.assignmentUrgentMaxOtmPercent = assignmentUrgentMaxOtmPercent
        self.assignmentMinAbsDelta = assignmentMinAbsDelta
        self.shortExpirationMaxDTE = max(0, shortExpirationMaxDTE)
        self.longExpirationMaxDTE = max(0, longExpirationMaxDTE)
        self.thisWeekMaxDTE = max(0, thisWeekMaxDTE)
        self.pinRiskMaxDTE = max(0, pinRiskMaxDTE)
        self.pinRiskMaxDistancePercent = max(0.0, pinRiskMaxDistancePercent)
        self.concentrationMaxNetLiqFraction = max(0.0, concentrationMaxNetLiqFraction)
    }

    public static let standard = RiskEvaluationThresholds()
}

/// Position-derived option or portfolio concentration risk alert shown in the Bell `Alerts` tab (`"From your positions"`, `PLAN.md` T05, `FEATURE-SPEC.md` §1, §6, `notifications.js`).
public struct RiskAlert: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let kind: RiskAlertKind
    public let positionId: String
    public let underlyingSymbol: String
    public let contractLabel: String
    public let title: String
    public let text: String
    /// True when urgent enough to light the toolbar Bell badge red and enter `Needs Action` (e.g. short option `< 3%` OTM or ITM, `0 DTE` ITM option, or expiration-day pin risk; `FEATURE-SPEC.md` §1, §7).
    public let isUrgent: Bool
    /// True when an option contract is currently strictly in the money (`otmPercent < 0`).
    public let isInTheMoney: Bool
    /// True when clicking the alert navigates to the underlying's Option Chain (`true` for option risks, `false` for stock/ETF concentration -> Chart).
    public let opensOptionChain: Bool
    /// Signed OTM percentage (`< 0` means in the money; `>= 0` means out of the money).
    public let otmPercent: Double?
    public let daysToExpiry: Int?
    public let netLiquidationSharePercent: Double?

    public init(
        id: String,
        kind: RiskAlertKind,
        positionId: String,
        underlyingSymbol: String,
        contractLabel: String,
        title: String,
        text: String,
        isUrgent: Bool,
        isInTheMoney: Bool = false,
        opensOptionChain: Bool,
        otmPercent: Double? = nil,
        daysToExpiry: Int? = nil,
        netLiquidationSharePercent: Double? = nil
    ) {
        self.id = id
        self.kind = kind
        self.positionId = positionId
        self.underlyingSymbol = underlyingSymbol
        self.contractLabel = contractLabel
        self.title = title
        self.text = text
        self.isUrgent = isUrgent
        self.isInTheMoney = isInTheMoney
        self.opensOptionChain = opensOptionChain
        self.otmPercent = otmPercent
        self.daysToExpiry = daysToExpiry
        self.netLiquidationSharePercent = netLiquidationSharePercent
    }

    /// Converts this risk alert into a `NotificationItem` for the `⇧⌘N` Notifications reading page when escalated (`FEATURE-SPEC.md` §7).
    public func toNotificationItem(timestamp: Date, id noticeId: String? = nil, facts: [NotificationFact]? = nil) -> NotificationItem {
        NotificationItem(
            id: noticeId ?? "risk-\(id)",
            timestamp: timestamp,
            kind: .optionRisk,
            symbol: underlyingSymbol,
            title: title,
            body: text,
            lead: text,
            actionGuidance: opensOptionChain
                ? "Review the position in the option chain: close the position, roll, or hold if the risk fits your plan."
                : "Review position sizing in Portfolio or hedge on the chart.",
            destination: opensOptionChain ? "chain" : "chart",
            actionLabel: opensOptionChain ? "Open the option chain" : "Show \(underlyingSymbol) chart",
            facts: facts ?? [
                NotificationFact(label: "Position", value: contractLabel),
                NotificationFact(label: "Symbol", value: underlyingSymbol)
            ],
            needsAction: isUrgent,
            isUnread: true
        )
    }
}

// MARK: - OptionRiskEvaluator

/// Evaluates held positions for short-option ITM/near-money assignment risk, upcoming DTE expiration, strike pin risk near expiry, and `> 25%` net-liquidation concentration (`PLAN.md` T05, `FEATURE-SPEC.md` §1, §6, `notifications.js`).
public enum OptionRiskEvaluator: Sendable {
    /// Computes signed out-of-the-money distance in percentage points (`notifications.js` line 64):
    /// - Put: `((underlyingPrice / strike) - 1) * 100` (`> 0` when OTM `underlying > strike`, `< 0` when ITM `underlying < strike`).
    /// - Call: `((strike / underlyingPrice) - 1) * 100` (`> 0` when OTM `underlying < strike`, `< 0` when ITM `underlying > strike`).
    public static func signedOtmPercent(
        right: OptionRight,
        strike: Double,
        underlyingPrice: Double
    ) -> Double? {
        guard strike.isFinite, strike > 0,
              underlyingPrice.isFinite, underlyingPrice > 0 else {
            return nil
        }
        switch right {
        case .put:
            return ((underlyingPrice / strike) - 1.0) * 100.0
        case .call:
            return ((strike / underlyingPrice) - 1.0) * 100.0
        }
    }

    /// Evaluates risk alerts directly from precomputed `PositionRow`s and optional `AccountFigures` (`notifications.js` `risks`).
    public static func evaluate(
        rows: [PositionRow],
        account: AccountFigures? = nil,
        netLiquidationOverride: Double? = nil,
        thresholds: RiskEvaluationThresholds = .standard,
        now: Date? = nil
    ) -> [RiskAlert] {
        let netLiq: Double?
        if let overrideNL = netLiquidationOverride, overrideNL.isFinite, overrideNL > 0 {
            netLiq = overrideNL
        } else if let acctNL = account?.netLiquidation, acctNL.isFinite, acctNL > 0 {
            netLiq = acctNL
        } else {
            netLiq = nil
        }

        var alerts: [RiskAlert] = []

        for row in rows {
            if row.isOption, let optSpec = row.contract.option {
                let spot = row.underlyingLastPrice
                let otm = spot.flatMap {
                    signedOtmPercent(right: optSpec.right, strike: optSpec.strike, underlyingPrice: $0)
                }
                let isITM = (otm ?? 1.0) < 0.0
                let dte = row.daysToExpiry

                // Already-expired contracts (`dte < 0`) do not emit active assignment, expiry, or pin-risk alerts, nor does one that has
                // stopped trading on its last day: nothing can be closed or rolled any more.
                let hasStopped = now.flatMap { now in
                    TradeDate(yyyymmdd: optSpec.expiry).map { OptionExpiryTime.secondsLeft(until: $0, at: now) <= 0 }
                } ?? false
                let isExpired = (dte ?? 0) < 0 || hasStopped
                if !isExpired {
                    let strikeDistancePct: Double?
                    if let spot, optSpec.strike > 0 {
                        strikeDistancePct = abs(spot - optSpec.strike) / optSpec.strike * 100.0
                    } else {
                        strikeDistancePct = nil
                    }

                    let qualifiesForPinRisk: Bool
                    if let dte, let strikeDistancePct {
                        qualifiesForPinRisk = dte <= thresholds.pinRiskMaxDTE
                            && strikeDistancePct <= thresholds.pinRiskMaxDistancePercent
                    } else {
                        qualifiesForPinRisk = false
                    }

                    // 1. Assignment / Strike pin-risk slot (`ANSWERS.md` T05: pin risk shows in the same place and style as the assignment warning, never as a second warning for the same contract).
                    if qualifiesForPinRisk, let dte, let spot, let strikeDistancePct {
                        let dteWords: String
                        if dte == 0 {
                            dteWords = "expiration today"
                        } else if dte == 1 {
                            dteWords = "1 day left"
                        } else {
                            dteWords = "\(dte) days left"
                        }
                        let distText = KeelFormat.decimal(strikeDistancePct, decimals: 1)
                        let spotText = KeelFormat.decimal(spot, decimals: 2)
                        let text = "Underlying \(spotText) is \(distText)% from the \(optSpec.strikeLabel) strike with \(dteWords): after-hours moves can flip exercise or assignment."

                        alerts.append(
                            RiskAlert(
                                id: "pin-\(row.id)",
                                kind: .pinRisk,
                                positionId: row.id,
                                underlyingSymbol: row.underlyingSymbol,
                                contractLabel: row.label,
                                title: "\(row.label) has pin risk near \(optSpec.strikeLabel)",
                                text: text,
                                isUrgent: dte == 0 || row.quantity < 0,
                                isInTheMoney: isITM,
                                opensOptionChain: true,
                                otmPercent: otm.map { PortfolioCalculator.cleanDecimal($0, decimals: 2) },
                                daysToExpiry: dte
                            )
                        )
                    } else if row.quantity < 0, let otm {
                        let delta = row.greeks?.delta
                        let triggeredByOtm = otm < thresholds.assignmentMaxOtmPercent
                        let triggeredByDelta: Bool
                        if let minDelta = thresholds.assignmentMinAbsDelta, let delta {
                            triggeredByDelta = abs(delta) >= minDelta
                        } else {
                            triggeredByDelta = false
                        }

                        if triggeredByOtm || triggeredByDelta {
                            let isUrgent = otm < thresholds.assignmentUrgentMaxOtmPercent || isITM
                            let moneynessWords = isITM ? "in the money" : "out of the money"
                            let absOtmText = KeelFormat.decimal(abs(otm), decimals: 1)
                            let deltaSuffix: String
                            if let delta {
                                deltaSuffix = " \u{00B7} delta \(KeelFormat.decimal(delta, decimals: 2))"
                            } else {
                                deltaSuffix = ""
                            }
                            let text = "Short \(KeelFormat.quantity(abs(row.quantity))) \u{00B7} \(absOtmText)% \(moneynessWords)\(deltaSuffix)"

                            alerts.append(
                                RiskAlert(
                                    id: "as-\(row.id)",
                                    kind: .assignment,
                                    positionId: row.id,
                                    underlyingSymbol: row.underlyingSymbol,
                                    contractLabel: row.label,
                                    title: "\(row.label) may be assigned",
                                    text: text,
                                    isUrgent: isUrgent,
                                    isInTheMoney: isITM,
                                    opensOptionChain: true,
                                    otmPercent: PortfolioCalculator.cleanDecimal(otm, decimals: 2),
                                    daysToExpiry: dte
                                )
                            )
                        }
                    }

                    // 2. Expiration / DTE risk (`id: "ex-<id>"`, `notifications.js` line 67 & `FEATURE-SPEC.md` §6–7).
                    if let dte {
                        let maxDTE = row.quantity < 0
                            ? thresholds.shortExpirationMaxDTE
                            : thresholds.longExpirationMaxDTE
                        if dte <= maxDTE {
                            let whenPhrase: String
                            if dte == 0 {
                                whenPhrase = "today"
                            } else if dte <= thresholds.thisWeekMaxDTE {
                                whenPhrase = "within \(thresholds.thisWeekMaxDTE) days"
                            } else {
                                whenPhrase = "in \(dte) days"
                            }
                            let actionText = row.quantity < 0
                                ? "Expiry \(optSpec.longExpiryLabel). Close the position, roll or let it expire."
                                : "Expiry \(optSpec.longExpiryLabel). Close the position, exercise or let it expire."
                            let isUrgent = (dte == 0 && (isITM || row.quantity < 0))

                            alerts.append(
                                RiskAlert(
                                    id: "ex-\(row.id)",
                                    kind: .expiration,
                                    positionId: row.id,
                                    underlyingSymbol: row.underlyingSymbol,
                                    contractLabel: row.label,
                                    title: "\(row.label) expires \(whenPhrase)",
                                    text: actionText,
                                    isUrgent: isUrgent,
                                    isInTheMoney: isITM,
                                    opensOptionChain: true,
                                    otmPercent: otm.map { PortfolioCalculator.cleanDecimal($0, decimals: 2) },
                                    daysToExpiry: dte
                                )
                            )
                        }
                    }
                }
            }

            // 4. Portfolio concentration risk (`> 25%` of net liquidation, `id: "cc-<id>"`, `notifications.js` line 70).
            if let netLiq, let mv = row.marketValue, mv.isFinite {
                let shareFraction = abs(mv) / netLiq
                if shareFraction > thresholds.concentrationMaxNetLiqFraction {
                    let sharePercent = shareFraction * 100.0
                    let tenPercentDollarMove = abs(mv) / 10.0
                    let title = "\(row.label) is \(KeelFormat.decimal(sharePercent, decimals: 0))% of net liquidation"
                    let text = "Above a quarter of the account. A 10% move is $\(KeelFormat.decimal(tenPercentDollarMove, decimals: 0))."

                    alerts.append(
                        RiskAlert(
                            id: "cc-\(row.id)",
                            kind: .concentration,
                            positionId: row.id,
                            underlyingSymbol: row.underlyingSymbol,
                            contractLabel: row.label,
                            title: title,
                            text: text,
                            isUrgent: false,
                            isInTheMoney: false,
                            opensOptionChain: row.isOption,
                            netLiquidationSharePercent: PortfolioCalculator.cleanDecimal(sharePercent, decimals: 2)
                        )
                    )
                }
            }
        }

        return alerts
    }

    /// Convenience overload computing `PositionRow`s from domain `Position`s and `Quote`s before running risk evaluation.
    public static func evaluate(
        positions: [Position],
        quotesBySymbol: [String: Quote],
        optionQuotesByContractId: [String: Quote] = [:],
        account: AccountFigures? = nil,
        referenceTradeDate: TradeDate,
        now: Date? = nil,
        thresholds: RiskEvaluationThresholds = .standard
    ) -> [RiskAlert] {
        let rows = PortfolioCalculator.positionRows(
            positions: positions,
            quotesBySymbol: quotesBySymbol,
            optionQuotesByContractId: optionQuotesByContractId,
            account: account,
            referenceTradeDate: referenceTradeDate,
            now: now
        )
        return evaluate(rows: rows, account: account, thresholds: thresholds, now: now)
    }
}
