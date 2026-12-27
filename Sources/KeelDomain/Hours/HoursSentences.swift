import Foundation

/// Canonical plain-English copy and combination checks for trading hours (`HOURS-SPEC.md` §2 & §3).
public enum HoursSentences: Sendable {
    // MARK: - Verbatim HOURS-SPEC.md §2 & §3 Sentences

    public static let optionsRegularOnly = "Options trade in regular hours only."
    public static let optionsNotAroundTheClock = "Options are not traded 24/7."
    public static let notTradedAroundTheClock = "IBKR does not trade this stock 24/7."
    public static let alwaysLimitOnly = "24/7 takes limit orders only."
    public static let alwaysDayAndGTCOnly = "24/7 takes DAY and GTC orders only."
    public static let alwaysNoBracket = "A stop and target cannot be attached to a 24/7 order (the stop is a stop order)."
    public static let alwaysNoIceberg = "24/7 does not take iceberg orders."
    public static let alwaysNoConditions = "24/7 does not take conditional orders."
    public static let alwaysNoGoodAfterTime = "24/7 does not take good-after-time orders."
    public static let rthOnlyTifs = "FOK and OPG orders work in regular trading hours only."
    public static let alwaysNeedsNewerGateway = "24/7 needs a newer version of IBKR\u{2019}s program. Update it, or choose Extended hours."
    public static let workingOrderKeepsHours = "IBKR keeps a working order in its trading hours: cancel it and place a new order to change them."
    public static let marketInExtendedWarning = "A market order fills in regular hours only. Use a limit to trade outside them."
    public static let alwaysRefused10378 = "IBKR does not trade this stock 24/7 (10378). Choose Extended hours."

    public static let fokOptionsOnly = "FOK is for options only."
    public static let opgNotForOptions = "OPG is not for options."
    public static let opgMarketOrLimitOnly = "OPG takes market or limit orders only."
    public static let bracketNoImmediateOrOpeningTif = "A stop and target cannot use IOC, FOK or OPG."
    public static let workingOrderTifChangeRule = "A working order can change its time in force only between DAY and GTC, or to IOC."

    public static let scheduleOverview = "ET \u{00B7} weekend Friday 8:00 PM\u{2013}Sunday 9:00 PM \u{00B7} Mon\u{2013}Fri: Early 8:00\u{2013}9:00 PM the evening before \u{00B7} overnight 9:00 PM\u{2013}4:00 AM \u{00B7} pre-market 4:00\u{2013}9:30 AM \u{00B7} regular 9:30 AM\u{2013}4:00 PM \u{00B7} after-hours 4:00\u{2013}8:00 PM"

    /// Minimum IB server version for `includeEarly` (`HOURS-SPEC.md` §2).
    public static let aroundTheClockServerVersion = 228

    // MARK: - Mirrored Inert Reasons (`HOURS-SPEC.md` §2)

    /// Mirrored reason shown on an order type that is not Limit when 24/7 is selected.
    public static func mirroredAlwaysLimitOnly(orderTypePhrase: String, allowsExtendedHours: Bool = true) -> String {
        let alternative = allowsExtendedHours ? "Regular or Extended hours" : "Regular hours"
        return "\(alwaysLimitOnly) Choose \(alternative) for \(orderTypePhrase)."
    }

    /// Mirrored reason shown on a time in force that 24/7 does not take.
    public static func mirroredAlwaysDayAndGTCOnly(tif: TimeInForce) -> String {
        let code = tif.rawValue
        let article = (code.hasPrefix("I") || code.hasPrefix("O")) ? "an" : "a"
        let alternative = tif.excludesExtendedHours ? "Regular hours" : "Regular or Extended hours"
        return "\(alwaysDayAndGTCOnly) Choose \(alternative) for \(article) \(code) order."
    }

    /// Mirrored reason shown on an opening-auction order type (`Limit on Open`) when 24/7 is selected.
    public static func mirroredAlwaysDayAndGTCOnly(orderTypePhrase: String) -> String {
        "\(alwaysDayAndGTCOnly) Choose Regular hours for \(orderTypePhrase)."
    }

    /// Mirrored reason shown on "Attach stop and target" when 24/7 is selected.
    public static let mirroredAlwaysNoBracket = "\(alwaysNoBracket) Choose Regular or Extended hours for a bracket."

    /// Unknown trading-hours key diagnostic (`DATA-KIT` review finding F15).
    public static func unknownTradingHoursProblem(rawValue: String) -> String {
        "Unknown trading hours \u{201C}\(rawValue)\u{201D}. Use regular, extended or always; this order would be Regular hours."
    }

    // MARK: - Review & Quote Hours Copy (`HOURS-SPEC.md` §2 & §3)

    /// The hours clause at the end of a review sentence: a day order says until when it works (`"extended hours (until 8:00 PM ET)"`, or
    /// `"until 5:00 PM ET"` on a half day), one that stays longer its hours of every day (`"extended hours (9:00 PM to 8:00 PM ET)"`), and one
    /// that works at every hour nothing (`"24/7"`).
    public static func reviewHoursClause(
        choice: TradingHoursChoice,
        tif: TimeInForce = .day,
        tradeDate: TradeDate,
        schedule: SessionSchedule = .usEquities
    ) -> String {
        guard choice != .earlyVenueOnly else { return choice.reviewWords }
        guard tif == .gtc || tif == .gtd else {
            let end = KeelFormat.timeOfDay(minute: choice.closingMinute(on: tradeDate, schedule: schedule))
            return "\(choice.reviewWords) (until \(end) ET)"
        }
        guard let span = schedule.dailySpan(of: choice) else { return choice.reviewWords }
        return "\(choice.reviewWords) (\(KeelFormat.timeOfDay(minute: span.start)) to \(KeelFormat.timeOfDay(minute: span.end)) ET)"
    }

    /// Formats an outside-regular-hours quote tag (`"After-hours 184.90 +0.30%"`) when `session` is an extended session (`weekend`, `early`, `overnight`, `pre`, `after`).
    public static func extendedSessionQuoteBadge(
        session: SessionKind,
        price: Double,
        referenceClose: Double,
        decimals: Int = 2
    ) -> String? {
        guard session.isExtendedSession,
              price.isFinite,
              referenceClose.isFinite,
              referenceClose > 0 else {
            return nil
        }
        let pct = ((price / referenceClose) - 1.0) * 100.0
        return "\(session.label) \(KeelFormat.decimal(price, decimals: decimals)) \(KeelFormat.percent(pct, decimals: 2))"
    }

    // MARK: - Combination Rule Evaluator (`HOURS-SPEC.md` §2 Table)

    /// Evaluates the bidirectional `HOURS-SPEC.md` §2 combination table for an order's hours, TIF, type, features, and Gateway server version.
    public static func checkCombinations(_ query: HoursCombinationQuery) -> HoursCombinationResult {
        var problems: [HoursCombinationProblem] = []
        let resolvedChoice: TradingHoursChoice
        if let rawHours = query.rawTradingHoursKey {
            if let parsed = TradingHoursChoice(rawValue: rawHours) {
                resolvedChoice = parsed
            } else {
                resolvedChoice = .regular
                problems.append(
                    HoursCombinationProblem(
                        field: "hours",
                        text: unknownTradingHoursProblem(rawValue: rawHours)
                    )
                )
            }
        } else {
            resolvedChoice = query.choice
        }

        let isOption = query.assetKind == .option
        let optionSupportsExtended = isOption
            && (query.optionHasExtendedHours || query.schedule?.hasExtendedSessions == true)
        let offeredChoices: [TradingHoursChoice]
        if isOption {
            offeredChoices = optionSupportsExtended ? [.regular, .extended] : [.regular]
        } else {
            offeredChoices = TradingHoursChoice.allCases
        }

        let extendedHoursHint: String?
        let choiceTimeRanges: [TradingHoursChoice: String]
        if optionSupportsExtended {
            let optSchedule: SessionSchedule
            if let explicit = query.schedule, explicit.hasExtendedSessions {
                optSchedule = explicit
            } else {
                optSchedule = SessionSchedule(profile: .extendedOptions, hasEarlySession: false)
            }
            extendedHoursHint = optSchedule.hint(for: .extended)
            var ranges: [TradingHoursChoice: String] = [:]
            for offered in offeredChoices {
                if let span = optSchedule.choiceTimeRange(for: offered) {
                    ranges[offered] = span
                }
            }
            choiceTimeRanges = ranges
        } else if !isOption {
            extendedHoursHint = TradingHoursChoice.extended.hint
            choiceTimeRanges = [:]
        } else {
            extendedHoursHint = nil
            choiceTimeRanges = [:]
        }

        let rawType = query.orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let normalizedType: String
        if rawType == "MKT+OPG" {
            normalizedType = "MKT"
        } else if rawType == "LMT+OPG" {
            normalizedType = "LMT"
        } else {
            normalizedType = rawType
        }

        func inertReason(for candidate: TradingHoursChoice) -> String? {
            if isOption && !optionSupportsExtended {
                return candidate == .regular ? nil : optionsRegularOnly
            }
            if isOption && candidate.reachesEarlyVenue {
                return optionsNotAroundTheClock
            }
            if query.isWorkingOrder {
                return candidate == resolvedChoice ? nil : workingOrderKeepsHours
            }
            switch candidate {
            case .regular:
                return nil
            case .extended:
                return query.tif.excludesExtendedHours ? rthOnlyTifs : nil
            case .always, .earlyVenueOnly:
                if let serverVersion = query.serverVersion, serverVersion < aroundTheClockServerVersion {
                    return alwaysNeedsNewerGateway
                }
                if !query.symbolSupportsEarly || query.schedule?.hasEarlySession == false {
                    return notTradedAroundTheClock
                }
                if normalizedType != "LMT" {
                    return alwaysLimitOnly
                }
                if query.tif != .day && query.tif != .gtc {
                    return alwaysDayAndGTCOnly
                }
                if query.hasBracket {
                    return alwaysNoBracket
                }
                if query.hasIceberg {
                    return alwaysNoIceberg
                }
                if query.hasCondition {
                    return alwaysNoConditions
                }
                if query.hasGoodAfterTime {
                    return alwaysNoGoodAfterTime
                }
                return nil
            }
        }

        func tifFactReason(for candidateTif: TimeInForce) -> String? {
            if query.isWorkingOrder && candidateTif != query.tif {
                let allowedModify: Bool
                switch (query.tif, candidateTif) {
                case (.day, .gtc), (.gtc, .day), (_, .ioc):
                    allowedModify = true
                default:
                    allowedModify = false
                }
                if !allowedModify {
                    return workingOrderTifChangeRule
                }
            }
            if candidateTif == .fok && !isOption {
                return fokOptionsOnly
            }
            if query.hasBracket && candidateTif.isRegularHoursOnly {
                return bracketNoImmediateOrOpeningTif
            }
            if candidateTif == .opg {
                if isOption {
                    return opgNotForOptions
                }
                if normalizedType != "MKT" && normalizedType != "LMT" {
                    return opgMarketOrLimitOnly
                }
            }
            return nil
        }

        var inertHours: [TradingHoursChoice: String] = [:]
        for choice in Set(TradingHoursChoice.allCases + [resolvedChoice]) {
            if let reason = inertReason(for: choice) {
                inertHours[choice] = reason
            }
        }

        var inertTifs: [TimeInForce: String] = [:]
        for candidateTif in TimeInForce.allCases {
            if resolvedChoice.reachesEarlyVenue && candidateTif != .day && candidateTif != .gtc {
                inertTifs[candidateTif] = mirroredAlwaysDayAndGTCOnly(tif: candidateTif)
            } else if resolvedChoice == .extended && candidateTif.excludesExtendedHours {
                inertTifs[candidateTif] = rthOnlyTifs
            } else if let fact = tifFactReason(for: candidateTif) {
                inertTifs[candidateTif] = fact
            }
        }

        if let selectedHoursProblem = inertHours[resolvedChoice] {
            problems.append(HoursCombinationProblem(field: "hours", text: selectedHoursProblem))
        }
        if let selectedTifProblem = tifFactReason(for: query.tif) ?? (query.isWorkingOrder ? inertTifs[query.tif] : nil) {
            problems.append(HoursCombinationProblem(field: "tif", text: selectedTifProblem))
        }

        let inertBracket: String?
        if resolvedChoice.reachesEarlyVenue {
            inertBracket = mirroredAlwaysNoBracket
        } else if query.tif.isRegularHoursOnly {
            inertBracket = bracketNoImmediateOrOpeningTif
        } else {
            inertBracket = nil
        }

        var warnings: [String] = []
        if let ignored = ignoredExtendedHours(of: normalizedType, chosen: resolvedChoice), !isOption || optionSupportsExtended {
            warnings.append(ignored)
        }

        let lockedReason: String?
        if isOption && !optionSupportsExtended {
            lockedReason = optionsRegularOnly
        } else if query.isWorkingOrder {
            lockedReason = workingOrderKeepsHours
        } else {
            lockedReason = nil
        }

        return HoursCombinationResult(
            isValid: problems.isEmpty,
            resolvedChoice: resolvedChoice,
            offeredChoices: offeredChoices,
            choiceTimeRanges: choiceTimeRanges,
            showsStockSessionBar: !isOption,
            extendedHoursHint: extendedHoursHint,
            lockedReason: lockedReason,
            problems: problems,
            warnings: warnings,
            inertHours: inertHours,
            inertTifs: inertTifs,
            inertBracket: inertBracket
        )
    }
}

/// Field-tagged problem produced by `HoursSentences.checkCombinations(_:)`.
public struct HoursCombinationProblem: Sendable, Hashable, Codable {
    public let field: String
    public let text: String

    public init(field: String, text: String) {
        self.field = field
        self.text = text
    }
}

/// Input parameters for checking `HOURS-SPEC.md` §2 trading-hours combinations.
public struct HoursCombinationQuery: Sendable, Hashable {
    public let assetKind: AssetKind
    public let orderType: String
    public let tif: TimeInForce
    public let choice: TradingHoursChoice
    public let rawTradingHoursKey: String?
    public let hasBracket: Bool
    public let hasIceberg: Bool
    public let hasCondition: Bool
    public let hasGoodAfterTime: Bool
    public let isWorkingOrder: Bool
    public let serverVersion: Int?
    public let symbolSupportsEarly: Bool
    public let optionHasExtendedHours: Bool
    public let schedule: SessionSchedule?

    public init(
        assetKind: AssetKind = .stock,
        orderType: String = "LMT",
        tif: TimeInForce = .day,
        choice: TradingHoursChoice = .regular,
        rawTradingHoursKey: String? = nil,
        hasBracket: Bool = false,
        hasIceberg: Bool = false,
        hasCondition: Bool = false,
        hasGoodAfterTime: Bool = false,
        isWorkingOrder: Bool = false,
        serverVersion: Int? = nil,
        symbolSupportsEarly: Bool = true,
        optionHasExtendedHours: Bool = false,
        schedule: SessionSchedule? = nil
    ) {
        self.assetKind = assetKind
        self.orderType = orderType
        self.tif = tif
        self.choice = choice
        self.rawTradingHoursKey = rawTradingHoursKey
        self.hasBracket = hasBracket
        self.hasIceberg = hasIceberg
        self.hasCondition = hasCondition
        self.hasGoodAfterTime = hasGoodAfterTime
        self.isWorkingOrder = isWorkingOrder
        self.serverVersion = serverVersion
        self.symbolSupportsEarly = symbolSupportsEarly
        self.optionHasExtendedHours = optionHasExtendedHours
        self.schedule = schedule
    }
}

/// Output of `HoursSentences.checkCombinations(_:)`.
public struct HoursCombinationResult: Sendable, Hashable {
    public let isValid: Bool
    public let resolvedChoice: TradingHoursChoice
    public let offeredChoices: [TradingHoursChoice]
    public let choiceTimeRanges: [TradingHoursChoice: String]
    public let showsStockSessionBar: Bool
    public let extendedHoursHint: String?
    public let lockedReason: String?
    public let problems: [HoursCombinationProblem]
    public let warnings: [String]
    public let inertHours: [TradingHoursChoice: String]
    public let inertTifs: [TimeInForce: String]
    public let inertBracket: String?

    public init(
        isValid: Bool,
        resolvedChoice: TradingHoursChoice,
        offeredChoices: [TradingHoursChoice] = TradingHoursChoice.allCases,
        choiceTimeRanges: [TradingHoursChoice: String] = [:],
        showsStockSessionBar: Bool = true,
        extendedHoursHint: String? = nil,
        lockedReason: String?,
        problems: [HoursCombinationProblem],
        warnings: [String],
        inertHours: [TradingHoursChoice: String],
        inertTifs: [TimeInForce: String],
        inertBracket: String?
    ) {
        self.isValid = isValid
        self.resolvedChoice = resolvedChoice
        self.offeredChoices = offeredChoices
        self.choiceTimeRanges = choiceTimeRanges
        self.showsStockSessionBar = showsStockSessionBar
        self.extendedHoursHint = extendedHoursHint
        self.lockedReason = lockedReason
        self.problems = problems
        self.warnings = warnings
        self.inertHours = inertHours
        self.inertTifs = inertTifs
        self.inertBracket = inertBracket
    }
}
