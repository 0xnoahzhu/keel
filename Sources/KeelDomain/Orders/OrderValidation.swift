import Foundation

/// Environment and contract capabilities used when validating an order draft or working order (`ORDER-WINDOW-TYPES.md` §1.5 & §2.4, `HOURS-SPEC.md` §2).
public struct OrderValidationContext: Sendable, Hashable, Codable {
    /// Connected IB Gateway `serverVersion` (`< 228` dims 24/7 with `HoursSentences.alwaysNeedsNewerGateway`).
    public let serverVersion: Int?
    /// Optional list of `ContractDetails.orderTypes` strings offered by IBKR for this contract (`R3`). When `nil`, falls back to `contract.supportedOrderTypes` if non-empty.
    public let supportedOrderTypes: [String]?
    /// Whether the contract participates in IBKR's `EARLY` venue (`8:00–9:00 PM` ET).
    public let symbolSupportsEarly: Bool
    /// True when modifying an already-working order (`R1` locks type and trading hours; TIF changes restricted to `DAY ⇄ GTC` or `-> IOC`).
    public let isWorkingOrder: Bool
    /// Optional `ContractDetails.ineligibilityReasonList` message when the account cannot trade this contract.
    public let ineligibilityReason: String?
    /// Optional pre-parsed `SessionSchedule` for `contract` (used to detect option extended-hours sessions when contract details came separately).
    public let schedule: SessionSchedule?
    /// Optional explicit override indicating whether an option contract has an extended session (`7:30–9:25 AM` and `until 4:15 PM ET`).
    public let optionHasExtendedHours: Bool?

    public init(
        serverVersion: Int? = nil,
        supportedOrderTypes: [String]? = nil,
        symbolSupportsEarly: Bool = true,
        isWorkingOrder: Bool = false,
        ineligibilityReason: String? = nil,
        schedule: SessionSchedule? = nil,
        optionHasExtendedHours: Bool? = nil
    ) {
        self.serverVersion = serverVersion
        self.supportedOrderTypes = supportedOrderTypes
        self.symbolSupportsEarly = symbolSupportsEarly
        self.isWorkingOrder = isWorkingOrder
        self.ineligibilityReason = ineligibilityReason
        self.schedule = schedule
        self.optionHasExtendedHours = optionHasExtendedHours
    }
}

/// Field-tagged validation problem produced by `OrderValidator` or `TicketCalculator`.
public struct OrderFieldProblem: Sendable, Hashable, Codable {
    public let field: String
    public let text: String

    public init(field: String, text: String) {
        self.field = field
        self.text = text
    }
}

/// Non-blocking validation warning produced by `OrderValidator`.
public struct OrderValidationWarning: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let text: String
    public let mustTick: Bool

    public init(id: String, text: String, mustTick: Bool = false) {
        self.id = id
        self.text = text
        self.mustTick = mustTick
    }
}

/// Complete bidirectional inert reasons across the type menu (`R1`–`R8`), trading hours, times in force, bracket switch, and `More from IB` items (`ORDER-WINDOW-TYPES.md` §1.5 & §2.4).
public struct OrderInertMatrix: Sendable, Hashable, Codable {
    /// Inert reason per `OrderMenuEntryId` (`nil` / absent when selectable).
    public let types: [OrderMenuEntryId: String]
    /// Inert reason per `TradingHoursChoice` (`nil` / absent when selectable).
    public let hours: [TradingHoursChoice: String]
    /// Inert reason per `TimeInForce` (`nil` / absent when selectable).
    public let tifs: [TimeInForce: String]
    /// Inert reason on the `Stop and target` switch (`nil` when selectable).
    public let bracket: String?
    /// Inert reason on `IB Adaptive` (`nil` when compatible).
    public let algo: String?
    /// Inert reason on `Send only when` conditions (`nil` when compatible).
    public let sendCondition: String?
    /// Inert reason on `Cancel if` condition (`nil` when compatible).
    public let cancelCondition: String?
    /// Inert reason on `Show only` (iceberg `displaySize`) (`nil` when compatible).
    public let iceberg: String?
    /// Inert reason on `One-time stop adjustment` (`nil` when compatible).
    public let adjustableStop: String?
    /// Inert reason on `Good after` time (`nil` when compatible).
    public let goodAfterTime: String?

    public init(
        types: [OrderMenuEntryId: String] = [:],
        hours: [TradingHoursChoice: String] = [:],
        tifs: [TimeInForce: String] = [:],
        bracket: String? = nil,
        algo: String? = nil,
        sendCondition: String? = nil,
        cancelCondition: String? = nil,
        iceberg: String? = nil,
        adjustableStop: String? = nil,
        goodAfterTime: String? = nil
    ) {
        self.types = types
        self.hours = hours
        self.tifs = tifs
        self.bracket = bracket
        self.algo = algo
        self.sendCondition = sendCondition
        self.cancelCondition = cancelCondition
        self.iceberg = iceberg
        self.adjustableStop = adjustableStop
        self.goodAfterTime = goodAfterTime
    }
}

/// Complete output of `OrderValidator.check(_:context:)`.
public struct OrderCheckResult: Sendable, Hashable, Codable {
    public let isValid: Bool
    public let menuEntryId: OrderMenuEntryId?
    public let resolvedHours: TradingHoursChoice
    public let offeredHoursChoices: [TradingHoursChoice]
    public let choiceTimeRanges: [TradingHoursChoice: String]
    public let showsStockSessionBar: Bool
    public let extendedHoursHint: String?
    public let lockedHoursReason: String?
    public let problems: [OrderFieldProblem]
    public let warnings: [OrderValidationWarning]
    public let inert: OrderInertMatrix
    public let moreFromIBSetCount: Int
    public let moreFromIBMisfitCount: Int
    public let moreFromIBHeader: String

    public init(
        isValid: Bool,
        menuEntryId: OrderMenuEntryId?,
        resolvedHours: TradingHoursChoice,
        offeredHoursChoices: [TradingHoursChoice] = TradingHoursChoice.allCases,
        choiceTimeRanges: [TradingHoursChoice: String] = [:],
        showsStockSessionBar: Bool = true,
        extendedHoursHint: String? = nil,
        lockedHoursReason: String?,
        problems: [OrderFieldProblem],
        warnings: [OrderValidationWarning],
        inert: OrderInertMatrix,
        moreFromIBSetCount: Int,
        moreFromIBMisfitCount: Int,
        moreFromIBHeader: String
    ) {
        self.isValid = isValid
        self.menuEntryId = menuEntryId
        self.resolvedHours = resolvedHours
        self.offeredHoursChoices = offeredHoursChoices
        self.choiceTimeRanges = choiceTimeRanges
        self.showsStockSessionBar = showsStockSessionBar
        self.extendedHoursHint = extendedHoursHint
        self.lockedHoursReason = lockedHoursReason
        self.problems = problems
        self.warnings = warnings
        self.inert = inert
        self.moreFromIBSetCount = moreFromIBSetCount
        self.moreFromIBMisfitCount = moreFromIBMisfitCount
        self.moreFromIBHeader = moreFromIBHeader
    }
}

/// Pure synchronous order combination and inert-matrix validator (`ORDER-TYPES.md`, `ORDER-WINDOW-TYPES.md`, `HOURS-SPEC.md`).
public enum OrderValidator: Sendable {
    public static let indexNotTradableReason =
        "An index cannot be traded. Trade its ETF."
    public static let adaptiveInertReason =
        "IB Adaptive works on limit and market orders in regular hours only."
    public static let stockSendConditionInertReason =
        "IB takes conditions on Limit, Market, MidPrice, Relative and Snap orders only."
    public static let optionSendConditionInertReason =
        "IB takes conditions on Limit, Market and Relative orders only."
    public static let stockCancelConditionInertReason =
        "Cancel if works on limit and midprice orders only."
    public static let optionCancelConditionInertReason =
        "Cancel if works on limit orders only."
    public static let icebergInertReason =
        "IB takes a display size on Limit orders only."
    public static let adjustableStopInertReason =
        "One-time stop adjustment: for stop orders only."
    public static let removeOrChooseAnotherTypeSuffix =
        " Remove it or choose another type."

    public static let comboRegularOnlyReason =
        "Combination orders trade in regular hours only."
    public static let comboNoFokReason =
        "Fill or kill is not offered for combination orders."
    public static let comboNoOpgReason =
        "Opening-auction orders are not offered for combinations."
    public static let comboNoBracketReason =
        "A stop and target cannot be attached to a combination order."
    public static let comboAllowedTypesReason =
        "Combination orders take Limit or Market only."

    /// Evaluates `R1`–`R8`, reverse trading-hours/TIF/bracket rules, `sv < 228` and 24/7, `BAG` combo constraints, and `More from IB` misfits for `draft`.
    public static func check(
        _ draft: OrderDraft,
        context: OrderValidationContext = .init()
    ) -> OrderCheckResult {
        let offered = resolvedOfferedTypes(contract: draft.contract, context: context)
        return evaluate(
            Input(
                contract: draft.contract,
                isCombo: draft.isCombo,
                orderType: draft.orderType,
                tif: draft.tif,
                tifBeforeOpeningAuction: draft.tifBeforeOpeningAuction,
                tradingHours: draft.tradingHours,
                rawTradingHoursKey: draft.rawTradingHoursKey,
                hasBracket: draft.hasBracket,
                hasIceberg: (draft.displaySize ?? 0) > 0,
                hasSendCondition: !draft.conditions.isEmpty,
                hasCancelCondition: draft.cancelCondition != nil,
                hasGoodAfterTime: !(draft.goodAfterTime?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                hasAlgo: !(draft.algoStrategy?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                hasAdjustableStop: draft.adjustableStop?.isConfigured == true,
                hasAllOrNone: false,
                hasOcaGroup: false
            ),
            offeredTypes: offered,
            context: context
        )
    }

    /// Evaluates combination rules and the bidirectional inert matrix for an existing `Order` record.
    public static func check(
        _ order: Order,
        context: OrderValidationContext = .init()
    ) -> OrderCheckResult {
        let offered = resolvedOfferedTypes(contract: order.contract, context: context)
        let inferredHours = inferTradingHours(of: order)
        return evaluate(
            Input(
                contract: order.contract,
                isCombo: order.isCombo,
                orderType: order.orderType,
                tif: order.tif,
                tifBeforeOpeningAuction: nil,
                tradingHours: inferredHours.choice,
                rawTradingHoursKey: inferredHours.invalidRawKey,
                hasBracket: false,
                hasIceberg: (order.displaySize ?? 0) > 0,
                hasSendCondition: !order.conditions.isEmpty && !order.conditionsCancelOrder,
                hasCancelCondition: !order.conditions.isEmpty && order.conditionsCancelOrder,
                hasGoodAfterTime: !(order.goodAfterTime?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                hasAlgo: !(order.algoStrategy?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true),
                hasAdjustableStop: order.adjustedOrderType != nil || order.adjustedTriggerPrice != nil || order.adjustedStopPrice != nil,
                hasAllOrNone: order.allOrNone,
                hasOcaGroup: !(order.ocaGroup?.isEmpty ?? true)
            ),
            offeredTypes: offered,
            context: context
        )
    }

    internal static func inferTradingHours(of order: Order) -> (choice: TradingHoursChoice, invalidRawKey: String?) {
        let trimmed = order.tradingHours.trimmingCharacters(in: .whitespacesAndNewlines)
        let wireInferred: TradingHoursChoice
        if order.includeEarly {
            wireInferred = .always
        } else if order.contract.exchange == "EARLY" {
            wireInferred = .earlyVenueOnly
        } else if order.outsideRth {
            wireInferred = .extended
        } else {
            wireInferred = .regular
        }
        if trimmed.isEmpty {
            return (wireInferred, nil)
        }
        if let parsed = TradingHoursChoice(rawValue: trimmed) {
            if parsed == .regular && wireInferred != .regular {
                return (wireInferred, nil)
            }
            return (parsed, nil)
        }
        // A word Keel does not know, such as one of the old choices, says nothing; what IB itself keeps of the order does.
        return wireInferred == .regular ? (.regular, order.tradingHours) : (wireInferred, nil)
    }

    // MARK: - Core Evaluator

    private struct Input {
        let contract: Contract
        let isCombo: Bool
        let orderType: String
        let tif: TimeInForce
        let tifBeforeOpeningAuction: TimeInForce?
        let tradingHours: TradingHoursChoice
        let rawTradingHoursKey: String?
        let hasBracket: Bool
        let hasIceberg: Bool
        let hasSendCondition: Bool
        let hasCancelCondition: Bool
        let hasGoodAfterTime: Bool
        let hasAlgo: Bool
        let hasAdjustableStop: Bool
        let hasAllOrNone: Bool
        let hasOcaGroup: Bool
    }

    private static func resolvedOfferedTypes(
        contract: Contract,
        context: OrderValidationContext
    ) -> Set<String>? {
        if let explicit = context.supportedOrderTypes {
            return Set(explicit.map(OrderMenuEntryId.canonicalAPIOrderType))
        }
        if !contract.supportedOrderTypes.isEmpty {
            return Set(contract.supportedOrderTypes.map(OrderMenuEntryId.canonicalAPIOrderType))
        }
        return nil
    }

    private static func evaluate(
        _ input: Input,
        offeredTypes: Set<String>?,
        context: OrderValidationContext
    ) -> OrderCheckResult {
        let normalizedType = OrderMenuEntryId.canonicalAPIOrderType(input.orderType)
        let isOption = input.contract.kind == .option
        let isIndex = input.contract.kind == .index

        if input.isCombo {
            return evaluateCombo(input, normalizedType: normalizedType, context: context)
        }

        let resolvedSchedule = context.schedule ?? input.contract.sessionSchedule()
        let optionHasExtended = isOption
            && (context.optionHasExtendedHours ?? resolvedSchedule.hasExtendedSessions)

        let hoursQuery = HoursCombinationQuery(
            assetKind: input.contract.kind,
            orderType: normalizedType,
            tif: input.tif,
            choice: input.tradingHours,
            rawTradingHoursKey: input.rawTradingHoursKey,
            hasBracket: input.hasBracket,
            hasIceberg: input.hasIceberg,
            hasCondition: input.hasSendCondition || input.hasCancelCondition,
            hasGoodAfterTime: input.hasGoodAfterTime,
            isWorkingOrder: context.isWorkingOrder,
            serverVersion: context.serverVersion,
            symbolSupportsEarly: context.symbolSupportsEarly,
            optionHasExtendedHours: optionHasExtended,
            schedule: resolvedSchedule
        )
        let hoursResult = HoursSentences.checkCombinations(hoursQuery)
        let hours = hoursResult.resolvedChoice
        let isAlways = hours.reachesEarlyVenue
        let entryId = OrderMenuEntryId.derive(orderType: normalizedType, tif: input.tif)
        let currentEntry = entryId.map(OrderMenu.entry(for:))

        // Leaving Market/Limit on Open gives DAY when picking MOC/LOC (`ORDER-WINDOW-TYPES.md` §7, `t_data.js` line 1277).
        let effectiveTifForCloseCheck: TimeInForce = (input.tif == .opg) ? .day : input.tif

        // 1. Type menu inert reasons R1..R8 (`ORDER-WINDOW-TYPES.md` §1.5, first matching rule wins).
        var inertTypes: [OrderMenuEntryId: String] = [:]
        for candidate in OrderMenu.entries {
            if let reason = menuInertReason(
                for: candidate,
                currentEntryId: entryId,
                isWorking: context.isWorkingOrder,
                isOption: isOption,
                offeredTypes: offeredTypes,
                hours: hours,
                tif: input.tif,
                effectiveTifForCloseCheck: effectiveTifForCloseCheck,
                hasBracket: input.hasBracket
            ) {
                inertTypes[candidate.id] = reason
            }
        }

        // 2. Mirror inert reasons on hours, TIF, and bracket (`ORDER-WINDOW-TYPES.md` §2.4).
        var inertHours = hoursResult.inertHours
        var inertTifs = hoursResult.inertTifs
        var inertBracket = hoursResult.inertBracket

        if let currentEntry {
            if !context.isWorkingOrder {
                if currentEntry.isRegularHoursOnly && (!isOption || optionHasExtended) {
                    let reason = "\(currentEntry.label) works in regular hours only."
                    inertHours[.extended] = reason
                    if !isOption {
                        inertHours[.always] = reason
                    }
                }
                if isOption && currentEntry.id != .limit && currentEntry.id != .market {
                    inertTifs[.fok] = OrderMenu.fokLimitAndMarketOnlyMirrorReason
                }
                if let bracketReason = currentEntry.bracketInertReason, !(isAlways && inertBracket != nil) {
                    inertBracket = bracketReason
                }
            }
            if currentEntry.id == .marketOnClose || currentEntry.id == .limitOnClose {
                let reason = "\(currentEntry.label) is a DAY order only."
                inertTifs[.gtc] = reason
                inertTifs[.ioc] = reason
                inertTifs[.gtd] = reason
            } else if context.isWorkingOrder && (currentEntry.id == .marketOnOpen || currentEntry.id == .limitOnOpen) {
                for candidateTif in TimeInForce.allCases where candidateTif != .opg {
                    inertTifs[candidateTif] = HoursSentences.workingOrderTifChangeRule
                }
            }
        }

        // 3. `More from IB` inert reasons (`ORDER-WINDOW-TYPES.md` §2.4).
        let inertAlgo: String? =
            (hours != .regular || !(currentEntry?.allowsAdaptiveAlgo == true))
            ? adaptiveInertReason
            : nil

        let inertSendCond: String?
        if isAlways {
            inertSendCond = HoursSentences.alwaysNoConditions
        } else if currentEntry?.allowsSendCondition(isOption: isOption) == true {
            inertSendCond = nil
        } else {
            inertSendCond = isOption ? optionSendConditionInertReason : stockSendConditionInertReason
        }

        let inertCancelCond: String?
        if isAlways {
            inertCancelCond = HoursSentences.alwaysNoConditions
        } else if currentEntry?.allowsCancelCondition(isOption: isOption) == true {
            inertCancelCond = nil
        } else {
            inertCancelCond = isOption ? optionCancelConditionInertReason : stockCancelConditionInertReason
        }

        let inertIceberg: String?
        if isAlways {
            inertIceberg = HoursSentences.alwaysNoIceberg
        } else if currentEntry?.allowsIceberg == true {
            inertIceberg = nil
        } else {
            inertIceberg = icebergInertReason
        }

        let inertAdjust: String? =
            (currentEntry?.allowsAdjustableStop == true)
            ? nil
            : adjustableStopInertReason

        let inertGoodAfter: String? = isAlways ? HoursSentences.alwaysNoGoodAfterTime : nil

        // 4. Problems list (`HOURS-SPEC.md` §2 + `ORDER-WINDOW-TYPES.md` §1.5 & §2.4).
        var problems: [OrderFieldProblem] = []

        func addProblem(field: String, text: String, replaceExistingField: Bool = false) {
            guard !text.isEmpty else { return }
            if let idx = problems.firstIndex(where: { $0.field == field }) {
                if replaceExistingField {
                    problems[idx] = OrderFieldProblem(field: field, text: text)
                }
                return
            }
            problems.append(OrderFieldProblem(field: field, text: text))
        }

        if isIndex {
            addProblem(field: "sym", text: indexNotTradableReason)
        }
        if let ineligible = context.ineligibilityReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ineligible.isEmpty {
            let clean = ineligible.hasSuffix(".") ? ineligible : "\(ineligible)."
            addProblem(field: "ineligible", text: "IB says your account cannot trade this: \(clean)")
        }

        for hp in hoursResult.problems {
            addProblem(field: hp.field, text: hp.text)
        }

        if currentEntry == nil {
            addProblem(field: "type", text: "Unknown order type \(normalizedType).")
        } else if let currentEntry, context.isWorkingOrder {
            if (currentEntry.id == .marketOnClose || currentEntry.id == .limitOnClose),
               input.tif != .day,
               let tifReason = inertTifs[input.tif] {
                addProblem(field: "tif", text: tifReason, replaceExistingField: true)
            }
        } else if let currentEntry, !context.isWorkingOrder {
            if isOption, let optReason = currentEntry.optionDimmedReason {
                addProblem(field: "type", text: optReason)
            }
            if let offeredTypes, !offeredTypes.contains(currentEntry.apiOrderType) {
                addProblem(field: "type", text: OrderMenu.notOfferedForContractReason)
            }
            if currentEntry.isRegularHoursOnly && hours != .regular && (!isOption || (optionHasExtended && hours == .extended)) {
                // Use the specific order-type mirror sentence (e.g. "Limit on Close works in regular hours only.").
                let hasUnknownHoursProblem = input.rawTradingHoursKey != nil && TradingHoursChoice(rawValue: input.rawTradingHoursKey ?? "") == nil
                addProblem(
                    field: "hours",
                    text: "\(currentEntry.label) works in regular hours only.",
                    replaceExistingField: !hasUnknownHoursProblem
                )
            }
            if (currentEntry.id == .marketOnClose || currentEntry.id == .limitOnClose),
               let tifReason = inertTifs[input.tif] {
                addProblem(field: "tif", text: tifReason)
            } else if isOption && input.tif == .fok, let fokReason = inertTifs[.fok] {
                addProblem(field: "tif", text: fokReason)
            }
            if input.hasBracket, let bracketReason = currentEntry.bracketInertReason {
                addProblem(field: "bracket", text: bracketReason)
            }

            if input.hasAlgo, let inertAlgo {
                addProblem(field: "algo", text: inertAlgo + removeOrChooseAnotherTypeSuffix)
            }
            if input.hasSendCondition, let inertSendCond, !isAlways {
                addProblem(field: "cond", text: inertSendCond + removeOrChooseAnotherTypeSuffix)
            }
            if input.hasCancelCondition, let inertCancelCond, !isAlways {
                addProblem(field: "cancelIf", text: inertCancelCond + removeOrChooseAnotherTypeSuffix)
            }
            if input.hasIceberg, let inertIceberg, !isAlways {
                addProblem(field: "iceberg", text: inertIceberg + removeOrChooseAnotherTypeSuffix)
            }
            if input.hasAdjustableStop, let inertAdjust {
                addProblem(field: "adjust", text: inertAdjust + removeOrChooseAnotherTypeSuffix)
            }
        }

        // 5. Disclosure header summary for `More from IB` (`ORDER-WINDOW-TYPES.md` §2.4).
        let moreSetFlags = [
            input.hasAlgo,
            input.hasSendCondition || input.hasCancelCondition,
            input.hasGoodAfterTime,
            input.hasIceberg,
            input.hasAdjustableStop
        ]
        let setCount = moreSetFlags.filter { $0 }.count
        let moreFields: Set<String> = ["algo", "cond", "cancelIf", "iceberg", "adjust"]
        let misfitCount = problems.filter { moreFields.contains($0.field) }.count
        let moreHeader: String
        if setCount == 0 {
            moreHeader = "More from IB"
        } else if misfitCount > 0 {
            moreHeader = "More from IB (\(setCount) set, \(misfitCount) does not fit)"
        } else {
            moreHeader = "More from IB (\(setCount) set)"
        }

        // 6. Non-blocking warnings (Market in Extended hours + N1/W10 unrecorded Extended-hours note).
        var warnings: [OrderValidationWarning] = hoursResult.warnings.map {
            OrderValidationWarning(id: "hours", text: $0, mustTick: false)
        }
        if let currentEntry,
           currentEntry.hasExtendedHoursUnrecordedNote,
           // What fills in regular hours only has its own line about them (A114).
           hours.filling(currentEntry.apiOrderType) == .extended,
           !isOption,
           !isIndex {
            warnings.append(
                OrderValidationWarning(
                    id: "W10",
                    text: "No IB answer is on record for \(currentEntry.phrase) outside regular hours. The IB preview checks it.",
                    mustTick: false
                )
            )
        }

        return OrderCheckResult(
            isValid: problems.isEmpty,
            menuEntryId: entryId,
            resolvedHours: hours,
            offeredHoursChoices: hoursResult.offeredChoices,
            choiceTimeRanges: hoursResult.choiceTimeRanges,
            showsStockSessionBar: hoursResult.showsStockSessionBar,
            extendedHoursHint: hoursResult.extendedHoursHint,
            lockedHoursReason: hoursResult.lockedReason,
            problems: problems,
            warnings: warnings,
            inert: OrderInertMatrix(
                types: inertTypes,
                hours: inertHours,
                tifs: inertTifs,
                bracket: inertBracket,
                algo: inertAlgo,
                sendCondition: inertSendCond,
                cancelCondition: inertCancelCond,
                iceberg: inertIceberg,
                adjustableStop: inertAdjust,
                goodAfterTime: inertGoodAfter
            ),
            moreFromIBSetCount: setCount,
            moreFromIBMisfitCount: misfitCount,
            moreFromIBHeader: moreHeader
        )
    }

    private static func menuInertReason(
        for candidate: OrderMenuEntry,
        currentEntryId: OrderMenuEntryId?,
        isWorking: Bool,
        isOption: Bool,
        offeredTypes: Set<String>?,
        hours: TradingHoursChoice,
        tif: TimeInForce,
        effectiveTifForCloseCheck: TimeInForce,
        hasBracket: Bool
    ) -> String? {
        // R1: Working order keeps its order type.
        if isWorking {
            return (candidate.id == currentEntryId) ? nil : OrderMenu.workingOrderKeepsTypeReason
        }
        // R2: Option ticket dims the 8 excluded entries with their verbatim reasons.
        if isOption, let optReason = candidate.optionDimmedReason {
            return optReason
        }
        // R3: ContractDetails.orderTypes filter.
        if let offeredTypes, !offeredTypes.contains(candidate.apiOrderType) {
            return OrderMenu.notOfferedForContractReason
        }
        // R4: 24/7.
        if hours.reachesEarlyVenue && candidate.id != .limit {
            if candidate.id == .limitOnOpen {
                return HoursSentences.mirroredAlwaysDayAndGTCOnly(orderTypePhrase: candidate.phrase)
            }
            return HoursSentences.mirroredAlwaysLimitOnly(
                orderTypePhrase: candidate.phrase,
                allowsExtendedHours: !candidate.isRegularHoursOnly
            )
        }
        // R5: Extended hours excludes the 9 regular-hours-only types.
        if hours == .extended && candidate.isRegularHoursOnly {
            return "\(candidate.label) works in regular hours only. Choose Regular hours first."
        }
        // R6: GTC, IOC, or GTD excludes Market on Close and Limit on Close.
        if (candidate.id == .marketOnClose || candidate.id == .limitOnClose),
           (effectiveTifForCloseCheck == .gtc || effectiveTifForCloseCheck == .ioc || effectiveTifForCloseCheck == .gtd) {
            return "\(candidate.label) is a DAY order only. Choose DAY first."
        }
        // R7: Option FOK takes Limit and Market only.
        if isOption && tif == .fok && candidate.id != .limit && candidate.id != .market {
            return OrderMenu.fokLimitAndMarketOnlyTypeMenuReason
        }
        // R8: Stop and target excludes trailing types and opening-auction types.
        if hasBracket && candidate.bracketInertReason != nil {
            if candidate.group == .trailing {
                return OrderMenu.bracketInertMenuTrailingReason
            }
            return OrderMenu.bracketInertMenuOpeningReason
        }
        return nil
    }

    private static func evaluateCombo(
        _ input: Input,
        normalizedType: String,
        context: OrderValidationContext
    ) -> OrderCheckResult {
        var problems: [OrderFieldProblem] = []
        if !input.contract.isTradable {
            problems.append(OrderFieldProblem(field: "sym", text: indexNotTradableReason))
        }
        if let ineligible = context.ineligibilityReason?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ineligible.isEmpty {
            let clean = ineligible.hasSuffix(".") ? ineligible : "\(ineligible)."
            problems.append(OrderFieldProblem(field: "ineligible", text: "IB says your account cannot trade this: \(clean)"))
        }
        if ComboOrderKind(rawValue: normalizedType) == nil {
            problems.append(OrderFieldProblem(field: "type", text: comboAllowedTypesReason))
        }
        if let rawHours = input.rawTradingHoursKey {
            if let parsed = TradingHoursChoice(rawValue: rawHours) {
                if parsed != .regular {
                    problems.append(OrderFieldProblem(field: "hours", text: comboRegularOnlyReason))
                }
            } else {
                problems.append(OrderFieldProblem(field: "hours", text: HoursSentences.unknownTradingHoursProblem(rawValue: rawHours)))
            }
        } else if input.tradingHours != .regular {
            problems.append(OrderFieldProblem(field: "hours", text: comboRegularOnlyReason))
        }
        if input.tif == .fok {
            problems.append(OrderFieldProblem(field: "tif", text: comboNoFokReason))
        } else if input.tif == .opg {
            problems.append(OrderFieldProblem(field: "tif", text: comboNoOpgReason))
        }
        if input.hasBracket {
            problems.append(OrderFieldProblem(field: "bracket", text: comboNoBracketReason))
        }
        if input.hasOcaGroup {
            problems.append(OrderFieldProblem(field: "oca", text: "SMART combination orders do not take One-Cancels-All groups."))
        }
        if input.hasAllOrNone {
            problems.append(OrderFieldProblem(field: "allOrNone", text: "SMART combination orders do not take All or None."))
        }
        if input.hasAlgo {
            problems.append(OrderFieldProblem(field: "algo", text: adaptiveInertReason + removeOrChooseAnotherTypeSuffix))
        }
        if input.hasSendCondition {
            problems.append(OrderFieldProblem(field: "cond", text: optionSendConditionInertReason + removeOrChooseAnotherTypeSuffix))
        }
        if input.hasCancelCondition {
            problems.append(OrderFieldProblem(field: "cancelIf", text: optionCancelConditionInertReason + removeOrChooseAnotherTypeSuffix))
        }
        if input.hasIceberg {
            problems.append(OrderFieldProblem(field: "iceberg", text: icebergInertReason + removeOrChooseAnotherTypeSuffix))
        }
        if input.hasAdjustableStop {
            problems.append(OrderFieldProblem(field: "adjust", text: adjustableStopInertReason + removeOrChooseAnotherTypeSuffix))
        }

        let moreSetFlags = [
            input.hasAlgo,
            input.hasSendCondition || input.hasCancelCondition,
            input.hasGoodAfterTime,
            input.hasIceberg,
            input.hasAdjustableStop
        ]
        let setCount = moreSetFlags.filter { $0 }.count
        let moreFields: Set<String> = ["algo", "cond", "cancelIf", "iceberg", "adjust"]
        let misfitCount = problems.filter { moreFields.contains($0.field) }.count
        let moreHeader: String
        if setCount == 0 {
            moreHeader = "More from IB"
        } else if misfitCount > 0 {
            moreHeader = "More from IB (\(setCount) set, \(misfitCount) does not fit)"
        } else {
            moreHeader = "More from IB (\(setCount) set)"
        }

        let inertHours: [TradingHoursChoice: String] = [
            .extended: comboRegularOnlyReason,
            .always: comboRegularOnlyReason
        ]
        let inertTifs: [TimeInForce: String] = [
            .fok: comboNoFokReason,
            .opg: comboNoOpgReason
        ]
        var inertTypes: [OrderMenuEntryId: String] = [:]
        for entry in OrderMenu.entries where entry.id != .limit && entry.id != .market {
            inertTypes[entry.id] = comboAllowedTypesReason
        }

        let entryId: OrderMenuEntryId? =
            (normalizedType == "LMT") ? .limit : (normalizedType == "MKT" ? .market : nil)

        return OrderCheckResult(
            isValid: problems.isEmpty,
            menuEntryId: entryId,
            resolvedHours: .regular,
            offeredHoursChoices: [.regular],
            choiceTimeRanges: [:],
            showsStockSessionBar: false,
            extendedHoursHint: nil,
            lockedHoursReason: comboRegularOnlyReason,
            problems: problems,
            warnings: [],
            inert: OrderInertMatrix(
                types: inertTypes,
                hours: inertHours,
                tifs: inertTifs,
                bracket: comboNoBracketReason,
                algo: adaptiveInertReason,
                sendCondition: optionSendConditionInertReason,
                cancelCondition: optionCancelConditionInertReason,
                iceberg: icebergInertReason,
                adjustableStop: adjustableStopInertReason,
                goodAfterTime: nil
            ),
            moreFromIBSetCount: setCount,
            moreFromIBMisfitCount: misfitCount,
            moreFromIBHeader: moreHeader
        )
    }
}
