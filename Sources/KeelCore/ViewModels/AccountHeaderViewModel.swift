import Foundation
import Synchronization
import KeelDomain
import KeelStorage

// MARK: - Semantic Value Tone & Account Header Layout

/// Resolved visual color role after applying the user's `RiseAndFallColorChoice` (`Green up` vs `Red up`, `GLASS-KIT.md`).
public enum SemanticColorRole: String, Sendable, Hashable, Codable, CaseIterable {
    case neutral
    case green
    case red
    case amber
}

/// Semantic directional or status tone for formatted numbers, P&L figures, and margin bands.
public enum SemanticValueTone: String, Sendable, Hashable, Codable, CaseIterable {
    case neutral
    case positive
    case negative
    case warning
    case critical

    /// Zero has no color, and neither has what is written as zero (`A103`).
    public static func forSignedNumber(_ value: Double?, decimals: Int = 2) -> SemanticValueTone {
        guard let value, value.isFinite, abs(value) >= 0.5 * pow(10, -Double(decimals)) else { return .neutral }
        return value >= 0.0 ? .positive : .negative
    }

    /// The color of what a symbol has moved: good news or bad news. The arrow and the sign tell the direction.
    public static func forChange(_ change: Double?, ofSymbol symbol: String) -> SemanticValueTone {
        // A cheap stock moves by less than a cent.
        forSignedNumber(Contract.risesWithFear(symbol) ? change.map { -$0 } : change, decimals: 4)
    }

    public static func forCushionBand(_ band: MarginCushionBand) -> SemanticValueTone {
        switch band {
        case .comfortable: return .positive
        case .watch: return .warning
        case .low, .belowZero: return .critical
        }
    }

    public func colorRole(riseAndFall: RiseAndFallColorChoice = .greenUp) -> SemanticColorRole {
        switch self {
        case .neutral:
            return .neutral
        case .positive:
            return riseAndFall.isSwapped ? .red : .green
        case .negative:
            return riseAndFall.isSwapped ? .green : .red
        case .warning:
            return .amber
        case .critical:
            return .red
        }
    }
}

/// Layout density of the Account figures summary (`account.js` `{layout: 'row'|'column'|'line'}`).
public enum AccountHeaderLayout: String, Sendable, Hashable, Codable, CaseIterable {
    case row
    case column
    case line
}

/// Mutable state slice for the Account header and What-If stress controls (`KeelStore.accountState`).
public struct AccountWorkspaceState: Sendable, Hashable, Codable {
    public var isDetailsExpanded: Bool
    public var whatIfMovePercent: Double
    public var whatIfMoveInputText: String?
    public var whatIfIVShiftPoints: Double
    public var whatIfDaysElapsed: Double

    public init(
        isDetailsExpanded: Bool = true,
        whatIfMovePercent: Double = -5.0,
        whatIfMoveInputText: String? = nil,
        whatIfIVShiftPoints: Double = 0.0,
        whatIfDaysElapsed: Double = 0.0
    ) {
        self.isDetailsExpanded = isDetailsExpanded
        self.whatIfMovePercent = WhatIfEngine.clampMove(whatIfMovePercent)
        self.whatIfMoveInputText = whatIfMoveInputText
        self.whatIfIVShiftPoints = whatIfIVShiftPoints
        self.whatIfDaysElapsed = whatIfDaysElapsed
    }
}

// MARK: - Account Header, Margin Outlook, & What-If View Models

/// One of the 6 primary hero account tiles (`Net liquidation`, `Day P&L`, `Unrealized`, `Realized today`, `Excess liquidity`, `Buying power`; `account.js` `tiles`).
public struct AccountHeroTileViewModel: Sendable, Hashable, Codable, Identifiable {
    public static let marginOutlookPopoverId = "account.margin"

    public let id: AccountFigureId
    public let caption: String
    public let formattedValue: String
    public let valueTone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let subtitle: String?
    public let subtitleTone: SemanticValueTone
    public let scenarioProjectionText: String?
    public let helpTooltip: String
    public let isHero: Bool
    public let isDimmedWhenFrozen: Bool
    public let opensMarginOutlookPopover: Bool
    public let cushionBand: MarginCushionBand?
    public let cushionBandWord: String?
    public let cushionBarPercent: Double?

    public init(
        id: AccountFigureId,
        caption: String,
        formattedValue: String,
        valueTone: SemanticValueTone,
        colorRole: SemanticColorRole,
        subtitle: String? = nil,
        subtitleTone: SemanticValueTone = .neutral,
        scenarioProjectionText: String? = nil,
        helpTooltip: String,
        isHero: Bool = false,
        isDimmedWhenFrozen: Bool = false,
        opensMarginOutlookPopover: Bool = false,
        cushionBand: MarginCushionBand? = nil,
        cushionBandWord: String? = nil,
        cushionBarPercent: Double? = nil
    ) {
        self.id = id
        self.caption = caption
        self.formattedValue = formattedValue
        self.valueTone = valueTone
        self.colorRole = colorRole
        self.subtitle = subtitle
        self.subtitleTone = subtitleTone
        self.scenarioProjectionText = scenarioProjectionText
        self.helpTooltip = helpTooltip
        self.isHero = isHero
        self.isDimmedWhenFrozen = isDimmedWhenFrozen
        self.opensMarginOutlookPopover = opensMarginOutlookPopover
        self.cushionBand = cushionBand
        self.cushionBandWord = cushionBandWord
        self.cushionBarPercent = cushionBarPercent
    }
}

/// One of the 7 collapsible detail figures beneath the 6 hero tiles (`Cash`, `Stock value`, `Option value`, `Initial margin`, `Maintenance margin`, `Leverage`, `Accrued dividends`; `account.js` `detail`).
public struct AccountDetailFigureViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: AccountFigureId
    public let caption: String
    public let formattedValue: String
    public let helpTooltip: String
    public let isMarginLoan: Bool

    public init(
        id: AccountFigureId,
        caption: String,
        formattedValue: String,
        helpTooltip: String,
        isMarginLoan: Bool = false
    ) {
        self.id = id
        self.caption = caption
        self.formattedValue = formattedValue
        self.helpTooltip = helpTooltip
        self.isMarginLoan = isMarginLoan
    }
}

/// Upcoming day-trade window cell inside `MarginOutlookPopoverViewModel` (`Mon`..`Thu`, `account.js` `marginPop`).
public struct MarginDayTradeForecastItem: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let dayLabel: String
    public let countText: String

    public init(id: String, dayLabel: String, countText: String) {
        self.id = id
        self.dayLabel = dayLabel
        self.countText = countText
    }
}

/// Presentation model for the `Margin Outlook` popover (`popover id: "account.margin"`, `account.js` `marginPop`).
public struct MarginOutlookPopoverViewModel: Sendable, Hashable, Codable {
    public let isOpen: Bool
    public let lookAheadTitle: String
    public let lookAheadWhenText: String
    public let lookAheadExcessLiquidityText: String
    public let lookAheadInitialMarginText: String
    public let lookAheadMaintenanceMarginText: String
    public let lookAheadAvailableFundsText: String
    public let lookAheadHelpText: String

    /// Empty without an option that expires: the whole part is left out.
    public let postExpirationTitle: String
    public let postExpirationExcessLiquidityText: String
    public let postExpirationMarginText: String
    public let postExpirationHelpText: String

    public let cushionText: String
    public let cushionBand: MarginCushionBand
    public let cushionTone: SemanticValueTone
    public let cushionHelpText: String

    public let smaText: String
    public let smaHelpText: String

    public let dayTradesLeftText: String
    public let upcomingDayTrades: [MarginDayTradeForecastItem]
    public let dayTradesHelpText: String
    public let freshnessStamp: String

    public init(
        isOpen: Bool,
        lookAheadTitle: String,
        lookAheadWhenText: String,
        lookAheadExcessLiquidityText: String,
        lookAheadInitialMarginText: String,
        lookAheadMaintenanceMarginText: String,
        lookAheadAvailableFundsText: String,
        lookAheadHelpText: String,
        postExpirationTitle: String,
        postExpirationExcessLiquidityText: String,
        postExpirationMarginText: String,
        postExpirationHelpText: String,
        cushionText: String,
        cushionBand: MarginCushionBand,
        cushionTone: SemanticValueTone,
        cushionHelpText: String,
        smaText: String,
        smaHelpText: String,
        dayTradesLeftText: String,
        upcomingDayTrades: [MarginDayTradeForecastItem],
        dayTradesHelpText: String,
        freshnessStamp: String
    ) {
        self.isOpen = isOpen
        self.lookAheadTitle = lookAheadTitle
        self.lookAheadWhenText = lookAheadWhenText
        self.lookAheadExcessLiquidityText = lookAheadExcessLiquidityText
        self.lookAheadInitialMarginText = lookAheadInitialMarginText
        self.lookAheadMaintenanceMarginText = lookAheadMaintenanceMarginText
        self.lookAheadAvailableFundsText = lookAheadAvailableFundsText
        self.lookAheadHelpText = lookAheadHelpText
        self.postExpirationTitle = postExpirationTitle
        self.postExpirationExcessLiquidityText = postExpirationExcessLiquidityText
        self.postExpirationMarginText = postExpirationMarginText
        self.postExpirationHelpText = postExpirationHelpText
        self.cushionText = cushionText
        self.cushionBand = cushionBand
        self.cushionTone = cushionTone
        self.cushionHelpText = cushionHelpText
        self.smaText = smaText
        self.smaHelpText = smaHelpText
        self.dayTradesLeftText = dayTradesLeftText
        self.upcomingDayTrades = upcomingDayTrades
        self.dayTradesHelpText = dayTradesHelpText
        self.freshnessStamp = freshnessStamp
    }
}

/// Quick-pick market move button (`−10%`, `−5%`, `+5%`, `+10%`) in the What-If stress pane.
public struct WhatIfPresetButtonViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let movePercent: Double
    public let label: String
    public let isSelected: Bool

    public init(id: String, movePercent: Double, label: String, isSelected: Bool) {
        self.id = id
        self.movePercent = movePercent
        self.label = label
        self.isSelected = isSelected
    }
}

/// Top-4 contributor row in the What-If stress pane (`account.js` `top`).
public struct WhatIfContributorRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let underlyingSymbol: String
    public let label: String
    public let formattedPnL: String
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let shareText: String
    public let isFocused: Bool

    public init(
        id: String,
        underlyingSymbol: String,
        label: String,
        formattedPnL: String,
        tone: SemanticValueTone,
        colorRole: SemanticColorRole,
        shareText: String,
        isFocused: Bool
    ) {
        self.id = id
        self.underlyingSymbol = underlyingSymbol
        self.label = label
        self.formattedPnL = formattedPnL
        self.tone = tone
        self.colorRole = colorRole
        self.shareText = shareText
        self.isFocused = isFocused
    }
}

/// Post-shock account balance summary item (`Net liquidation`, `Excess liquidity`, `Buying power`).
public struct WhatIfAfterMetricViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let caption: String
    public let formattedValue: String

    public init(id: String, caption: String, formattedValue: String) {
        self.id = id
        self.caption = caption
        self.formattedValue = formattedValue
    }
}

/// Presentation model for the Portfolio `What-If` stress bar and `−20%..+20%` P&L curve (`FEATURE-SPEC.md` §2, `account.js` `whatif`).
public struct WhatIfStressViewModel: Sendable, Hashable, Codable {
    public static let plotWidth: Double = 400.0
    public static let plotHeight: Double = 150.0

    public let isOpen: Bool
    public let isAvailable: Bool
    public let disabledReason: String?
    public let movePercent: Double
    public let formattedMoveLabel: String
    public let moveInputText: String
    public let sliderProgressPercent: Double
    public let focusUnderlyingSymbol: String?
    public let chartTitle: String
    public let scenario: StressScenario?
    public let curvePoints: [StressCurvePoint]
    public let svgCurvePath: String
    public let zeroLineY: Double
    public let currentMoveX: Double
    public let yHighLabel: String
    public let yLowLabel: String
    public let currentCurvePnLText: String
    public let currentCurveTone: SemanticValueTone
    public let totalPnLText: String
    public let totalTone: SemanticValueTone
    public let presetSteps: [WhatIfPresetButtonViewModel]
    public let topContributors: [WhatIfContributorRowViewModel]
    public let afterAccountMetrics: [WhatIfAfterMetricViewModel]
    public let provenanceNote: String
    /// What the mark before the sums means; `nil` without a mark.
    public var sumNote: String?
}

/// Complete testable presentation model for the Portfolio Account header, collapsible detail figures, Margin Outlook popover, and What-If stress pane (`PLAN.md` T16).
public struct AccountHeaderViewModel: Sendable, Hashable, Codable {
    public let layout: AccountHeaderLayout
    public let accountView: AccountView
    public let tiles: [AccountHeroTileViewModel]
    public let detailFigures: [AccountDetailFigureViewModel]
    public let isDetailsExpanded: Bool
    public let isFrozen: Bool
    public let isReplay: Bool
    public let freshnessStamp: String
    public let marginOutlook: MarginOutlookPopoverViewModel
    public let whatIf: WhatIfStressViewModel

    /// Stands in for the account until IB has sent it; `build(hasArrived: false)` shows a dash for every figure.
    /// They are nobody's: the number is an invented one, and no figure of them is ever shown or sent.
    static let figuresBeforeArrival: AccountFigures = {
        do {
            return try AccountFigures(
                accountId: AccountNumber(written: "DU0000000"),
                netLiquidation: 0, dayPnL: 0, unrealizedPnL: 0, realizedPnL: 0, excessLiquidity: 0, buyingPower: 0,
                initialMargin: 0, maintenanceMargin: 0, cash: 0, stockMarketValue: 0, optionMarketValue: 0,
                equityWithLoan: 0, availableFunds: 0, leverage: 0, dayTradesRemaining: 0
            )
        } catch {
            preconditionFailure("Empty account figures must be valid.")
        }
    }()

    // MARK: - Pure Deterministic Builder

    public static func build(
        snapshot: AccountFigures,
        hasArrived: Bool = true,
        upcomingTradingDays: [TradeDate] = [],
        livePnL: LiveAccountPnLUpdate? = nil,
        positionRows: [PositionRow],
        accountState: AccountWorkspaceState = AccountWorkspaceState(),
        isWhatIfOpen: Bool = false,
        selectedPositionId: String? = nil,
        isMarginPopoverOpen: Bool = false,
        isConnected: Bool = true,
        lostConnectionAtLabel: String? = nil,
        standing: QuoteStanding? = nil,
        replayDayLabel: String? = nil,
        riseAndFall: RiseAndFallColorChoice = .greenUp,
        layout: AccountHeaderLayout = .row,
        localizer: Localizer = .english,
        dayOfRealizedProfit: TradeDate? = nil,
        now: Date
    ) -> AccountHeaderViewModel {
        let isReplay = (replayDayLabel != nil)
        let isFrozen = (!isConnected || standing != nil) && !isReplay
        let focusSymbol: String?
        if let selectedPositionId {
            focusSymbol = positionRows.first(where: { $0.id == selectedPositionId })?.underlyingSymbol
        } else {
            focusSymbol = nil
        }

        let scenario: StressScenario?
        if isWhatIfOpen && !isReplay {
            scenario = WhatIfEngine.evaluate(
                movePercent: accountState.whatIfMovePercent,
                rows: positionRows,
                account: AccountProjection.mergingLivePnL(
                    snapshot: snapshot,
                    livePnL: livePnL,
                    positionRows: positionRows
                ),
                focusUnderlyingSymbol: focusSymbol,
                ivShiftPoints: accountState.whatIfIVShiftPoints,
                daysElapsed: accountState.whatIfDaysElapsed,
                now: now
            )
        } else {
            scenario = nil
        }

        let projected = AccountProjection.project(
            snapshot: snapshot,
            livePnL: livePnL,
            positionRows: positionRows,
            stressScenario: scenario,
            isConnected: isConnected,
            lostConnectionAtLabel: lostConnectionAtLabel,
            replayDayLabel: replayDayLabel
        )

        let phraseBook = PhraseBook(localizer: localizer)
        let dayNames = WorkspaceDayNames(language: localizer.language)
        let refTradeDate = replayDayLabel.flatMap { TradingPhrases(localizer: localizer, now: now).parsedDay($0) }
            ?? SessionSchedule.usEquities.tradeDate(at: now)
        let asOf: String
        if let asOfDate = projected.figures.asOfTimestamp {
            asOf = localizer.formattedTime(of: asOfDate, relativeTo: refTradeDate)
        } else if let asOfMinute = projected.figures.asOfMinuteET {
            asOf = localizer.formattedTime(
                easternCalendarDate: EasternWallTime(date: now).calendarDate,
                minuteET: asOfMinute,
                relativeTo: refTradeDate
            )
        } else {
            asOf = projected.figures.asOfLabel ?? localizer.string("tradeDetail.now").lowercased()
        }
        let localizedStamp: String
        if !hasArrived {
            localizedStamp = localizer.string("account.stampWaiting")
        } else if let replayDayLabel {
            localizedStamp = localizer.format("account.stampReplay", asOf, dayNames.translated(replayDayLabel))
        } else if isFrozen {
            localizedStamp = standing.map { localizer.standingMark($0, now: now) }
                ?? lostConnectionAtLabel.map(phraseBook.frozenSince)
                ?? localizer.string("phrase.frozen")
        } else if !projected.isAccountReady {
            localizedStamp = localizer.format("account.stampResetting", asOf)
        } else {
            localizedStamp = localizer.format("account.stampLive", asOf)
        }

        let bandWord: String
        switch projected.cushionBand {
        case .comfortable: bandWord = localizer.string("account.band.comfortable")
        case .watch: bandWord = localizer.string("account.band.watch")
        case .low: bandWord = localizer.string("account.band.low")
        case .belowZero: bandWord = localizer.string("account.band.belowZero")
        }
        let isBandKnown = !isReplay && !projected.figures.missing.contains(.excessLiquidity)
        let isBelowZero = projected.cushionBand == .belowZero && isBandKnown
        let bandTip = layout == .line && isBandKnown ? localizer.format("account.bandNow", bandWord) : nil

        let heroById = Dictionary(uniqueKeysWithValues: projected.heroTiles.map { ($0.id, $0) })

        // What the account has not told yet stands as a dash.
        func shown(_ text: String?) -> String {
            hasArrived ? text ?? KeelFormat.emDash : KeelFormat.emDash
        }

        // `Realized today`, or `Realized Dec 22` while IBKR still reports the profit of that day.
        let realizedCaption = dayOfRealizedProfit.map { localizer.slotted("account.realizedOn", ["day": dayNames.date($0)]) }
            ?? localizer.string("account.realizedToday")

        func makeTile(
            _ id: AccountFigureId,
            captionKey: String,
            tone: SemanticValueTone,
            subtitle: String? = nil,
            subtitleTone: SemanticValueTone = .neutral,
            isHero: Bool = false,
            dimWhenFrozen: Bool = false,
            opensMargin: Bool = false,
            band: MarginCushionBand? = nil,
            word: String? = nil,
            barPct: Double? = nil,
            extraTipSuffix: String? = nil
        ) -> AccountHeroTileViewModel {
            let entry = heroById[id]
            let note = entry?.scenarioProjectionText == nil ? nil : scenario?.note(localizer: localizer)
            let gap = localizer.language == .simplifiedChinese ? "" : " "
            let help = ([Self.help(id, localizer)] + [opensMargin ? localizer.string("portfolio.figure.help.click") : nil, extraTipSuffix, note].compactMap { $0 })
                .joined(separator: gap)
            return AccountHeroTileViewModel(
                id: id,
                caption: id == .realizedPnL ? realizedCaption : localizer.string(captionKey),
                formattedValue: shown(entry?.formattedValue),
                valueTone: hasArrived ? tone : .neutral,
                colorRole: (hasArrived ? tone : .neutral).colorRole(riseAndFall: riseAndFall),
                subtitle: hasArrived ? subtitle : nil,
                subtitleTone: subtitleTone,
                scenarioProjectionText: entry?.scenarioProjectionText,
                helpTooltip: help,
                isHero: isHero,
                isDimmedWhenFrozen: dimWhenFrozen && isFrozen,
                opensMarginOutlookPopover: opensMargin,
                cushionBand: hasArrived ? band : nil,
                cushionBandWord: hasArrived ? word : nil,
                cushionBarPercent: hasArrived ? barPct : nil
            )
        }

        let missing = projected.figures.missing
        // Without IBKR's figure there is no band to name and no bar to draw.
        let hasBand = !isReplay && layout != .line && !missing.contains(.excessLiquidity)
        let dayTone = missing.contains(.dayPnL) ? .neutral : SemanticValueTone.forSignedNumber(projected.figures.dayPnL)
        let unrTone = missing.contains(.unrealizedPnL) ? .neutral : SemanticValueTone.forSignedNumber(projected.figures.unrealizedPnL)
        let realTone = missing.contains(.realizedPnL) ? .neutral : SemanticValueTone.forSignedNumber(projected.figures.realizedPnL)

        let fullSixTiles: [AccountHeroTileViewModel] = [
            makeTile(
                .netLiquidation,
                captionKey: layout == .line ? "account.netLiqShort" : "account.netLiquidation",
                tone: .neutral,
                isHero: true
            ),
            makeTile(
                .dayPnL,
                captionKey: "account.dayPnL",
                tone: dayTone,
                subtitle: layout == .line ? nil : heroById[.dayPnL]?.subtitle,
                subtitleTone: dayTone,
                dimWhenFrozen: true
            ),
            makeTile(
                .unrealizedPnL,
                captionKey: "account.unrealized",
                tone: unrTone,
                dimWhenFrozen: true
            ),
            makeTile(
                .realizedPnL,
                captionKey: "account.realizedToday",
                tone: realTone
            ),
            makeTile(
                .excessLiquidity,
                captionKey: layout == .line ? "account.excessLiqShort" : "account.excessLiquidity",
                tone: isBelowZero ? .critical : .neutral,
                opensMargin: true,
                band: !hasBand ? nil : projected.cushionBand,
                word: !hasBand ? nil : bandWord,
                barPct: !hasBand ? nil : projected.cushionBarPercent,
                extraTipSuffix: isBelowZero ? localizer.string("account.belowZero.help") : bandTip
            ),
            makeTile(
                .buyingPower,
                captionKey: "account.buyingPower",
                tone: .neutral,
                opensMargin: true
            )
        ]

        let visibleTiles: [AccountHeroTileViewModel]
        if layout == .line {
            visibleTiles = [fullSixTiles[0], fullSixTiles[1], fullSixTiles[4]]
        } else {
            visibleTiles = fullSixTiles
        }

        let detailKeyMap: [(AccountFigureId, String)] = [
            (.cash, projected.isMarginLoan ? "account.cashMarginLoan" : "account.cash"),
            (.stockValue, "account.stockValue"),
            (.optionValue, "account.optionValue"),
            (.initialMargin, "account.initialMargin"),
            (.maintenanceMargin, "account.maintenanceMargin"),
            (.leverage, "account.leverage"),
            (.accruedDividends, "account.accruedDividends")
        ]
        let detailById = Dictionary(uniqueKeysWithValues: projected.detailItems.map { ($0.id, $0) })
        let detailFigures: [AccountDetailFigureViewModel] = detailKeyMap.map { id, key in
            let entry = detailById[id]
            return AccountDetailFigureViewModel(
                id: id,
                caption: localizer.string(key),
                formattedValue: shown(entry?.formattedValue),
                helpTooltip: Self.help(id, localizer),
                isMarginLoan: id == .cash && projected.isMarginLoan
            )
        }

        // Margin Outlook Popover (`account.margin`)
        let rawOutlook = projected.marginOutlook
        /// A negative number of day trades is IBKR's word for "as many as you like".
        func dayTrades(_ count: Int) -> String { count < 0 ? localizer.string("account.dayTrades.unlimited") : String(count) }
        let dayTradesToday = rawOutlook.dayTradesTodayText.map { _ in dayTrades(projected.figures.dayTradesRemaining) }
        let upcomingTrades: [MarginDayTradeForecastItem] = upcomingTradingDays.enumerated().map { idx, day in
            let countString: String
            if rawOutlook.upcomingDayTrades.indices.contains(idx) {
                countString = dayTrades(rawOutlook.upcomingDayTrades[idx])
            } else {
                countString = dayTradesToday ?? KeelFormat.emDash
            }
            return MarginDayTradeForecastItem(
                id: "ac-dt\(idx)",
                dayLabel: dayNames.weekday(day),
                countText: shown(countString)
            )
        }
        let engineText = EngineText(localizer: localizer, now: now)
        let postExpirationTitle = projected.figures.postExpiration.map {
            localizer.format("account.marginPostExpiryTitle", dayNames.translated($0.expiryLabel))
        } ?? ""
        let lookAheadWhenText: String
        if let la = projected.figures.lookAhead {
            lookAheadWhenText = Self.cachedLookAheadWhenText(
                atTimestamp: la.atTimestamp,
                atMinute: la.atMinute,
                atLabel: la.atLabel,
                now: now,
                localizer: localizer
            )
        } else {
            lookAheadWhenText = ""
        }
        let lookAheadHelpText = Self.cachedExplainedHelp(rawOutlook.lookAheadHelpText, refTradeDate: refTradeDate, now: now, localizer: localizer)
        let postExpirationHelpText = Self.cachedExplainedHelp(rawOutlook.postExpirationHelpText, refTradeDate: refTradeDate, now: now, localizer: localizer)
        let marginOutlookVM = MarginOutlookPopoverViewModel(
            isOpen: isMarginPopoverOpen,
            lookAheadTitle: localizer.string("account.marginLookAheadTitle"),
            lookAheadWhenText: lookAheadWhenText,
            lookAheadExcessLiquidityText: shown(rawOutlook.lookAheadExcessLiquidityText),
            lookAheadInitialMarginText: shown(rawOutlook.lookAheadInitialMarginText),
            lookAheadMaintenanceMarginText: shown(rawOutlook.lookAheadMaintenanceMarginText),
            lookAheadAvailableFundsText: shown(rawOutlook.lookAheadAvailableFundsText),
            lookAheadHelpText: lookAheadHelpText,
            postExpirationTitle: postExpirationTitle,
            postExpirationExcessLiquidityText: shown(rawOutlook.postExpirationExcessLiquidityText),
            postExpirationMarginText: shown(rawOutlook.postExpirationMarginText),
            postExpirationHelpText: postExpirationHelpText,
            cushionText: shown(rawOutlook.cushionText),
            cushionBand: rawOutlook.cushionBand,
            cushionTone: isBandKnown || isReplay ? SemanticValueTone.forCushionBand(rawOutlook.cushionBand) : .neutral,
            cushionHelpText: Self.help(.cushion, localizer),
            smaText: shown(rawOutlook.smaText),
            smaHelpText: Self.help(.sma, localizer),
            dayTradesLeftText: shown(dayTradesToday),
            upcomingDayTrades: upcomingTrades,
            dayTradesHelpText: Self.help(.dayTradesLeft, localizer),
            freshnessStamp: localizer.format("account.marginOutlookStamp", asOf)
        )

        // What-If Stress ViewModel (`account.js` `whatif`)
        let whatIfVM = buildWhatIfViewModel(
            scenario: scenario,
            accountState: accountState,
            isReplay: isReplay,
            isBuyingPowerMissing: missing.contains(.buyingPower),
            isExcessMissing: missing.contains(.excessLiquidity),
            riseAndFall: riseAndFall,
            localizer: localizer,
            engineText: engineText
        )

        return AccountHeaderViewModel(
            layout: layout,
            accountView: projected,
            tiles: visibleTiles,
            detailFigures: detailFigures,
            isDetailsExpanded: accountState.isDetailsExpanded,
            isFrozen: isFrozen,
            isReplay: isReplay,
            freshnessStamp: localizedStamp,
            marginOutlook: marginOutlookVM,
            whatIf: whatIfVM
        )
    }

    private static func buildWhatIfViewModel(
        scenario: StressScenario?,
        accountState: AccountWorkspaceState,
        isReplay: Bool,
        isBuyingPowerMissing: Bool,
        isExcessMissing: Bool,
        riseAndFall: RiseAndFallColorChoice,
        localizer: Localizer,
        engineText: EngineText
    ) -> WhatIfStressViewModel {
        let clampedMove = WhatIfEngine.clampMove(accountState.whatIfMovePercent)
        let formattedMove = WhatIfEngine.formatMoveLabel(clampedMove)
        let defaultInput = formattedMove.hasSuffix("%")
            ? String(formattedMove.dropLast())
            : formattedMove
        let inputText = accountState.whatIfMoveInputText ?? defaultInput
        let progress = ((clampedMove + 20.0) / 40.0) * 100.0

        let presets: [WhatIfPresetButtonViewModel] = WhatIfEngine.presetMoveSteps.map { step in
            let sign = step < 0 ? KeelFormat.minusSign : "+"
            return WhatIfPresetButtonViewModel(
                id: "ac-m\(step < 0 ? "m" : "p")\(Int(abs(step)))",
                movePercent: step,
                label: "\(sign)\(Int(abs(step)))%",
                isSelected: abs(step - clampedMove) < 1e-6
            )
        }

        guard let scenario else {
            return WhatIfStressViewModel(
                isOpen: false,
                isAvailable: !isReplay,
                disabledReason: isReplay ? localizer.string("account.whatIfReplayBlocked") : nil,
                movePercent: clampedMove,
                formattedMoveLabel: formattedMove,
                moveInputText: inputText,
                sliderProgressPercent: progress,
                focusUnderlyingSymbol: nil,
                chartTitle: localizer.string("account.whatIfTitleAccount"),
                scenario: nil,
                curvePoints: [],
                svgCurvePath: "",
                zeroLineY: WhatIfStressViewModel.plotHeight / 2.0,
                currentMoveX: (progress / 100.0) * WhatIfStressViewModel.plotWidth,
                yHighLabel: "0",
                yLowLabel: "0",
                currentCurvePnLText: "0",
                currentCurveTone: .neutral,
                totalPnLText: "0.00",
                totalTone: .neutral,
                presetSteps: presets,
                topContributors: [],
                afterAccountMetrics: [],
                provenanceNote: WhatIfEngine.provenanceNote
            )
        }

        let pts = scenario.curve
        let lo = pts.map(\.pnl).min() ?? 0.0
        let hi = pts.map(\.pnl).max() ?? 0.0
        let pad = ((hi - lo) * 0.08 > 0.001) ? ((hi - lo) * 0.08) : 1.0
        let y0 = lo - pad
        let y1 = hi + pad
        let w = WhatIfStressViewModel.plotWidth
        let h = WhatIfStressViewModel.plotHeight

        func xFor(_ move: Double) -> Double {
            ((move + 20.0) / 40.0) * w
        }
        func yFor(_ pnl: Double) -> Double {
            guard abs(y1 - y0) > 1e-9 else { return h / 2.0 }
            return h - ((pnl - y0) / (y1 - y0)) * h
        }

        let pathSegments = pts.enumerated().map { idx, pt in
            let cmd = idx == 0 ? "M" : "L"
            return String(format: "%@%.1f %.1f", locale: Locale(identifier: "en_US_POSIX"), cmd, xFor(pt.movePercent), yFor(pt.pnl))
        }
        let svgPath = pathSegments.joined(separator: " ")

        let currentTone = SemanticValueTone.forSignedNumber(scenario.focusedPnL)
        let totalTone = SemanticValueTone.forSignedNumber(scenario.totalPnL)

        let title: String
        if let focus = scenario.focusUnderlyingSymbol {
            title = localizer.format("account.whatIfTitleSymbol", focus)
        } else {
            title = localizer.string("account.whatIfTitleAccount")
        }

        let contributors: [WhatIfContributorRowViewModel] = scenario.topContributors.map { row in
            let pnl = row.scenarioPnL ?? 0
            let tone = SemanticValueTone.forSignedNumber(pnl)
            // From the amounts: the share of the table is rounded already, and 26.47 % is not 27 %.
            let share = abs(scenario.totalPnL) > 1e-9 ? pnl / scenario.totalPnL * 100 : 0
            return WhatIfContributorRowViewModel(
                id: row.id,
                underlyingSymbol: row.underlyingSymbol,
                label: engineText.explained(row.label),
                formattedPnL: KeelFormat.signed(pnl, decimals: 2),
                tone: tone,
                colorRole: tone.colorRole(riseAndFall: riseAndFall),
                shareText: "\(KeelFormat.decimal(share, decimals: 0))%",
                isFocused: scenario.focusUnderlyingSymbol == row.underlyingSymbol
            )
        }

        /// A sum that lacks a position bears the mark; without any price to move there is none.
        func marked(_ value: Double?, focus: String? = nil, _ text: (Double) -> String) -> String {
            let rows = scenario.rows.filter { focus == nil || $0.underlyingSymbol == focus }
            guard let value, rows.isEmpty || rows.contains(where: { $0.scenarioPnL != nil }) else { return KeelFormat.emDash }
            return (rows.contains { $0.scenarioPnL == nil || $0.isBetaAssumed } ? scenario.mark : "") + text(value)
        }
        func plain(_ value: Double) -> String { KeelFormat.decimal(value, decimals: 2) }

        let afterMetrics: [WhatIfAfterMetricViewModel] = [
            WhatIfAfterMetricViewModel(
                id: "nl",
                caption: localizer.string("account.netLiquidation"),
                formattedValue: marked(scenario.netLiquidationAfter, plain)
            ),
            WhatIfAfterMetricViewModel(
                id: "ex",
                caption: localizer.string("account.excessLiquidity"),
                formattedValue: isExcessMissing ? KeelFormat.emDash : marked(scenario.excessLiquidityAfter, plain)
            ),
            WhatIfAfterMetricViewModel(
                id: "bp",
                caption: localizer.string("account.buyingPower"),
                formattedValue: isBuyingPowerMissing ? KeelFormat.emDash : marked(scenario.buyingPowerAfter, plain)
            )
        ]

        return WhatIfStressViewModel(
            isOpen: true,
            isAvailable: true,
            disabledReason: nil,
            movePercent: scenario.movePercent,
            formattedMoveLabel: scenario.formattedMoveLabel,
            moveInputText: inputText,
            sliderProgressPercent: ((scenario.movePercent + 20.0) / 40.0) * 100.0,
            focusUnderlyingSymbol: scenario.focusUnderlyingSymbol,
            chartTitle: title,
            scenario: scenario,
            curvePoints: pts,
            svgCurvePath: svgPath,
            zeroLineY: yFor(0.0),
            currentMoveX: xFor(scenario.movePercent),
            yHighLabel: KeelFormat.signed(hi, decimals: 0),
            yLowLabel: KeelFormat.signed(lo, decimals: 0),
            currentCurvePnLText: marked(scenario.focusedPnL, focus: scenario.focusUnderlyingSymbol) { KeelFormat.signed($0, decimals: 0) },
            currentCurveTone: currentTone,
            totalPnLText: marked(scenario.totalPnL) { KeelFormat.signed($0, decimals: 2) },
            totalTone: totalTone,
            presetSteps: presets,
            topContributors: contributors,
            afterAccountMetrics: afterMetrics,
            provenanceNote: WhatIfEngine.provenanceNote,
            sumNote: scenario.note(localizer: localizer)
        )
    }
}

extension StressScenario {
    /// What the mark before a sum of What If means: positions that are not in it, and positions reckoned with a beta of 1.
    /// `ids`: the positions of the sum; all of them when `nil`.
    func note(for ids: Set<String>? = nil, localizer: Localizer) -> String? {
        func sentence(_ all: [String], _ one: String, _ many: String) -> String? {
            let count = all.count { ids?.contains($0) ?? true }
            return count == 0 ? nil : count == 1 ? localizer.string(one) : localizer.format(many, String(count))
        }
        let sentences = [
            sentence(unmovedPositionIds, "portfolio.whatif.unmovedOne", "portfolio.whatif.unmovedMany"),
            sentence(assumedBetaPositionIds, "portfolio.whatif.betaOne", "portfolio.whatif.betaMany")
        ].compactMap(\.self)
        return sentences.isEmpty ? nil : sentences.joined(separator: "\n")
    }
}

extension AccountHeaderViewModel {
    private struct LookAheadWhenKey: Hashable, Sendable {
        let language: SupportedLanguage
        let clockId: UInt64
        let tsMinute: Int?
        let etMinute: Int?
        let etDay: TradeDate?
        let atLabel: String?
    }

    private static let lookAheadWhenCache = Mutex<[LookAheadWhenKey: String]>([:])

    private static func cachedLookAheadWhenText(
        atTimestamp: Date?,
        atMinute: Int?,
        atLabel: String?,
        now: Date,
        localizer: Localizer
    ) -> String {
        let tsMin = atTimestamp.map { Int($0.timeIntervalSince1970.rounded(.down)) / 60 }
        let etDay: TradeDate? = (atTimestamp == nil && atMinute != nil && !localizer.clock.isDefault)
            ? EasternWallTime(date: now).calendarDate
            : nil
        let key = LookAheadWhenKey(
            language: localizer.language,
            clockId: localizer.clock.identity,
            tsMinute: tsMin,
            etMinute: atMinute,
            etDay: etDay,
            atLabel: atLabel
        )
        if let hit = lookAheadWhenCache.withLock({ $0[key] }) { return hit }
        let built: String
        if localizer.clock.isDefault {
            built = atLabel.map { localizer.format("account.marginLookAheadWhen", $0) } ?? ""
        } else if let ts = atTimestamp {
            built = localizer.format("time.account.marginLookAheadWhen", localizer.formattedTimeWithZone(of: ts))
        } else if let min = atMinute, let day = etDay {
            built = localizer.format("time.account.marginLookAheadWhen", localizer.formattedTimeWithZone(easternCalendarDate: day, minuteET: min))
        } else {
            built = atLabel.map { localizer.format("account.marginLookAheadWhen", $0) } ?? ""
        }
        lookAheadWhenCache.withLock { cache in
            if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
            cache[key] = built
        }
        return built
    }

    private struct ExplainedHelpKey: Hashable, Sendable {
        let language: SupportedLanguage
        let clockId: UInt64
        let refTradeDate: TradeDate
        let localDay: Int
        let raw: String
    }

    private static let explainedHelpCache = Mutex<[ExplainedHelpKey: String]>([:])

    private static func cachedExplainedHelp(
        _ raw: String,
        refTradeDate: TradeDate,
        now: Date,
        localizer: Localizer
    ) -> String {
        if localizer.language == .english && localizer.clock.isDefault { return raw }
        let localDay = localizer.clock.localEpochDay(of: now)
        let key = ExplainedHelpKey(
            language: localizer.language,
            clockId: localizer.clock.identity,
            refTradeDate: refTradeDate,
            localDay: localDay,
            raw: raw
        )
        if let hit = explainedHelpCache.withLock({ $0[key] }) { return hit }
        let built = EngineText(localizer: localizer, now: now).explained(raw)
        explainedHelpCache.withLock { cache in
            if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
            cache[key] = built
        }
        return built
    }

    /// What a figure of the account means, in the language on show.
    static func help(_ id: AccountFigureId, _ localizer: Localizer) -> String { localizer.string("portfolio.figure.help.\(id.rawValue)") }
}
