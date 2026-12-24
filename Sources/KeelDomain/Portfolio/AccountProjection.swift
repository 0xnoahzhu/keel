import Foundation

// MARK: - Margin Cushion Bands and 18 Account Figures

/// Margin-cushion safety band beneath `Excess liquidity` (`25%` and `10%` edges, `account.js` `level`, `account.md`).
public enum MarginCushionBand: String, Sendable, Hashable, Codable, CaseIterable {
    /// `excessLiquidity / netLiquidation >= 25%` (`0.25`).
    case comfortable
    /// `10% <= excessLiquidity / netLiquidation < 25%` (`0.10..<0.25`).
    case watch
    /// `0 <= excessLiquidity / netLiquidation < 10%` (`0..<0.10`).
    case low
    /// `excessLiquidity < 0`: the account does not meet its margin requirement.
    case belowZero

    public static let comfortableThreshold: Double = 0.25
    public static let watchThreshold: Double = 0.10

    public var label: String { rawValue }

    /// Classifies `excessLiquidity / netLiquidation` against the `25%` and `10%` edges (`account.js` line 22).
    public static func classify(excessLiquidity: Double, netLiquidation: Double) -> MarginCushionBand {
        if excessLiquidity < 0 { return .belowZero }
        guard excessLiquidity.isFinite, netLiquidation.isFinite, netLiquidation > 0 else {
            return .low
        }
        return classify(cushionFraction: excessLiquidity / netLiquidation)
    }

    /// Classifies a normalized cushion fraction (`0.49` = `49%`) against `0.25` and `0.10`.
    public static func classify(cushionFraction: Double) -> MarginCushionBand {
        guard cushionFraction.isFinite else { return .low }
        if cushionFraction >= comfortableThreshold {
            return .comfortable
        }
        if cushionFraction >= watchThreshold {
            return .watch
        }
        return cushionFraction < 0 ? .belowZero : .low
    }
}

/// Identifiers for all 18 user-facing account figures in `DATA-KIT.md` (`ACCOUNT_HELP` keys in `keel-data.js`).
public enum AccountFigureId: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case netLiquidation = "netLiq"
    case dayPnL = "dayPnl"
    case unrealizedPnL = "unrealized"
    case realizedPnL = "realized"
    case excessLiquidity = "excessLiquidity"
    case buyingPower = "buyingPower"
    case initialMargin = "initMargin"
    case maintenanceMargin = "maintMargin"
    case cash = "cash"
    case stockValue = "stockValue"
    case optionValue = "optionValue"
    case leverage = "leverage"
    case accruedDividends = "accruedDividends"
    case sma = "sma"
    case cushion = "cushion"
    case dayTradesLeft = "dayTradesLeft"
    case lookAhead = "lookAhead"
    case postExpiration = "postExpiration"

    public var id: String { rawValue }

    /// True when the figure streams in real time from `reqPnL` rather than waiting on IB's 3-minute `asOf` account refresh (`DATA-KIT.md`).
    public var isLivePnL: Bool {
        switch self {
        case .dayPnL, .unrealizedPnL, .realizedPnL:
            return true
        default:
            return false
        }
    }

    /// Verbatim hover explanation from `KD.ACCOUNT_HELP` (`keel-data.js` lines 125–142).
    public func helpText(
        lookAheadAtLabel: String? = nil,
        postExpirationLabel: String? = nil
    ) -> String {
        switch self {
        case .netLiquidation:
            return "What the account would be worth if you closed everything now (IB: Net Liquidation Value)."
        case .dayPnL:
            return "What the account made or lost today, counted from yesterday\u{2019}s close (IB: Daily P&L)."
        case .unrealizedPnL:
            return "Gain or loss on what you still hold, against what you paid for it (IB: Unrealized P&L)."
        case .realizedPnL:
            return "Gain or loss locked in by today\u{2019}s closing trades, after commission (IB: Realized P&L)."
        case .excessLiquidity:
            return "How far the account is above its maintenance margin: at zero IB starts closing positions."
        case .buyingPower:
            return "How much more stock you could buy on margin right now."
        case .initialMargin:
            return "The margin IB asks for to open what you hold (IB: Initial Margin Requirement)."
        case .maintenanceMargin:
            return "The margin you must keep to hold what you have (IB: Maintenance Margin Requirement)."
        case .cash:
            return "Cash in the account; below zero it is a margin loan you pay interest on (IB: Total Cash Value)."
        case .stockValue:
            return "What your shares are worth at the last price (IB: Stock Market Value)."
        case .optionValue:
            return "What your options are worth at their marks; short options count against you (IB: Option Market Value)."
        case .leverage:
            return "Everything you hold, long and short, divided by net liquidation (IB: Gross Position Value over Net Liquidation)."
        case .accruedDividends:
            return "Dividends you have earned that IB has not paid in yet (IB: Accrued Dividend)."
        case .sma:
            return "A Reg T credit line that grows when your positions gain (IB: Special Memorandum Account)."
        case .cushion:
            return "Excess liquidity as a share of net liquidation: the room before a margin call."
        case .dayTradesLeft:
            return "Day trades you can still make in five days before the pattern day trader rule applies (IB: Day Trades Remaining)."
        case .lookAhead:
            return lookAheadAtLabel.map { "What the margin will be after the next margin change, at \($0) today (IB: Look Ahead values)." }
                ?? "What the margin will be after the next margin change (IB: Look Ahead values)."
        case .postExpiration:
            guard let postExpirationLabel else {
                return "What the margin and the excess would be if the next options expire as they stand (IB: Post-Expiration values)."
            }
            return "What the margin and the excess would be if the options expiring \(postExpirationLabel) expire as they stand (IB: Post-Expiration values)."
        }
    }
}

/// Formatted single entry among the 18 canonical account figures (`account.js`, `DATA-KIT.md`).
public struct AccountFigureEntry: Sendable, Hashable, Codable, Identifiable {
    public let id: AccountFigureId
    public let caption: String
    public let formattedValue: String
    /// The number `formattedValue` was made from (the cushion as a fraction); `nil` where the text is a dash or a word.
    public let rawValue: Double?
    public let subtitle: String?
    public let scenarioProjectionText: String?
    public let helpText: String
    public let isLivePnL: Bool
    public let isDimmedWhenFrozen: Bool

    public init(
        id: AccountFigureId,
        caption: String,
        formattedValue: String,
        rawValue: Double? = nil,
        subtitle: String? = nil,
        scenarioProjectionText: String? = nil,
        helpText: String,
        isLivePnL: Bool,
        isDimmedWhenFrozen: Bool = false
    ) {
        self.id = id
        self.caption = caption
        self.formattedValue = formattedValue
        self.rawValue = rawValue
        self.subtitle = subtitle
        self.scenarioProjectionText = scenarioProjectionText
        self.helpText = helpText
        self.isLivePnL = isLivePnL
        self.isDimmedWhenFrozen = isDimmedWhenFrozen
    }
}

/// Margin Outlook popover projection (`account.js` `marginPop`, `DATA-KIT.md`).
public struct MarginOutlookView: Sendable, Hashable, Codable {
    public let lookAheadTitle: String
    public let lookAheadWhenLabel: String
    public let lookAheadInitialMarginText: String
    public let lookAheadMaintenanceMarginText: String
    public let lookAheadExcessLiquidityText: String
    public let lookAheadAvailableFundsText: String
    public let lookAheadHelpText: String

    public let postExpirationTitle: String
    public let postExpirationMarginText: String
    public let postExpirationExcessLiquidityText: String
    public let postExpirationHelpText: String

    public let cushionText: String
    public let cushionBand: MarginCushionBand
    public let cushionHelpText: String

    public let smaText: String
    public let smaHelpText: String

    /// `nil` when `dayTradesRemaining < 0` (unlimited / non-PDT account per `acct-system.md`).
    public let dayTradesTodayText: String?
    public let upcomingDayTrades: [Int]
    public let dayTradesHelpText: String
    public let freshnessStamp: String

    public init(
        lookAheadTitle: String,
        lookAheadWhenLabel: String,
        lookAheadInitialMarginText: String,
        lookAheadMaintenanceMarginText: String,
        lookAheadExcessLiquidityText: String,
        lookAheadAvailableFundsText: String,
        lookAheadHelpText: String,
        postExpirationTitle: String,
        postExpirationMarginText: String,
        postExpirationExcessLiquidityText: String,
        postExpirationHelpText: String,
        cushionText: String,
        cushionBand: MarginCushionBand,
        cushionHelpText: String,
        smaText: String,
        smaHelpText: String,
        dayTradesTodayText: String?,
        upcomingDayTrades: [Int],
        dayTradesHelpText: String,
        freshnessStamp: String
    ) {
        self.lookAheadTitle = lookAheadTitle
        self.lookAheadWhenLabel = lookAheadWhenLabel
        self.lookAheadInitialMarginText = lookAheadInitialMarginText
        self.lookAheadMaintenanceMarginText = lookAheadMaintenanceMarginText
        self.lookAheadExcessLiquidityText = lookAheadExcessLiquidityText
        self.lookAheadAvailableFundsText = lookAheadAvailableFundsText
        self.lookAheadHelpText = lookAheadHelpText
        self.postExpirationTitle = postExpirationTitle
        self.postExpirationMarginText = postExpirationMarginText
        self.postExpirationExcessLiquidityText = postExpirationExcessLiquidityText
        self.postExpirationHelpText = postExpirationHelpText
        self.cushionText = cushionText
        self.cushionBand = cushionBand
        self.cushionHelpText = cushionHelpText
        self.smaText = smaText
        self.smaHelpText = smaHelpText
        self.dayTradesTodayText = dayTradesTodayText
        self.upcomingDayTrades = upcomingDayTrades
        self.dayTradesHelpText = dayTradesHelpText
        self.freshnessStamp = freshnessStamp
    }
}

/// Complete projected view of the 18 account figures, combining IB's 3-minute `asOf` snapshot with live `reqPnL`, cushion bands, margin outlook, and optional What-If scenario overlays (`PLAN.md` T05, `account.js`).
public struct AccountView: Sendable, Hashable, Codable {
    public static let accountResettingNotice = "IB is resetting account values"
    /// What -1 of IBKR means: no limit, and not "not known".
    public static let unlimitedDayTrades = "Unlimited"

    /// Projected `AccountFigures` (3-minute `asOf` balances preserved, live P&L applied).
    public let figures: AccountFigures
    /// Return on prior-close net liquidation (`dayPnL / (netLiquidation - dayPnL) * 100`, e.g. `+2.32`).
    public let dayPnLPercent: Double?
    /// Cushion band (`comfortable` >= 25%, `watch` >= 10%, `low` < 10%).
    public let cushionBand: MarginCushionBand
    /// Clamped `0...100` bar width percentage (`(excessLiquidity / netLiquidation) * 100`).
    public let cushionBarPercent: Double
    /// True when `cash < 0` (`"Cash (margin loan)"`).
    public let isMarginLoan: Bool
    /// `"Cash (margin loan)"` when `cash < 0`, else `"Cash"`.
    public let cashCaption: String
    public let isFrozen: Bool
    public let isReplay: Bool
    /// False when IB sends `AccountReady = false` during server reset (`acct-system.md` line 163).
    public let isAccountReady: Bool
    /// Freshness stamp (`"as of 1:50 PM · IB updates these about every 3 minutes"`, frozen, or replay copy).
    public let freshnessStamp: String
    /// The 6 primary hero tiles (`Net liquidation`, `Day P&L`, `Unrealized`, `Realized today`, `Excess liquidity`, `Buying power`).
    public let heroTiles: [AccountFigureEntry]
    /// The 7 secondary detail line items (`Cash`, `Stock value`, `Option value`, `Initial margin`, `Maintenance margin`, `Leverage`, `Accrued dividends`).
    public let detailItems: [AccountFigureEntry]
    /// All 18 `AccountFigureId` entries in canonical order.
    public let allFigures: [AccountFigureEntry]
    /// Margin Outlook popover values (`Look-Ahead`, `Post-Expiration`, `Cushion`, `SMA`, `Day Trades Remaining`).
    public let marginOutlook: MarginOutlookView

    public init(
        figures: AccountFigures,
        dayPnLPercent: Double?,
        cushionBand: MarginCushionBand,
        cushionBarPercent: Double,
        isMarginLoan: Bool,
        cashCaption: String,
        isFrozen: Bool,
        isReplay: Bool,
        isAccountReady: Bool,
        freshnessStamp: String,
        heroTiles: [AccountFigureEntry],
        detailItems: [AccountFigureEntry],
        allFigures: [AccountFigureEntry],
        marginOutlook: MarginOutlookView
    ) {
        self.figures = figures
        self.dayPnLPercent = dayPnLPercent
        self.cushionBand = cushionBand
        self.cushionBarPercent = cushionBarPercent
        self.isMarginLoan = isMarginLoan
        self.cashCaption = cashCaption
        self.isFrozen = isFrozen
        self.isReplay = isReplay
        self.isAccountReady = isAccountReady
        self.freshnessStamp = freshnessStamp
        self.heroTiles = heroTiles
        self.detailItems = detailItems
        self.allFigures = allFigures
        self.marginOutlook = marginOutlook
    }
}

// MARK: - Raw IB Account Tag / Value Input (`$LEDGER-` & Cushion Normalization)

/// Single raw `(key, value, currency)` tag from IB `reqAccountSummary` or `reqAccountUpdates` (`IB-INTERFACES.md` §3, §4.5, §7).
public struct RawIBAccountTagValue: Sendable, Hashable, Codable {
    public let key: String
    public let value: String
    public let currency: String

    public init(key: String, value: String, currency: String = "USD") {
        self.key = key
        self.value = value
        self.currency = currency
    }
}

/// Live real-time P&L stream snapshot from IB `reqPnL` (or summed live `PositionRow`s).
public struct LiveAccountPnLUpdate: Sendable, Hashable, Codable {
    public let dayPnL: Double?
    public let unrealizedPnL: Double?
    public let realizedPnL: Double?

    public init(
        dayPnL: Double? = nil,
        unrealizedPnL: Double? = nil,
        realizedPnL: Double? = nil
    ) {
        self.dayPnL = dayPnL
        self.unrealizedPnL = unrealizedPnL
        self.realizedPnL = realizedPnL
    }
}

// MARK: - AccountProjection

/// Projects 18 account figures by merging live P&L onto IB's 3-minute `asOf` snapshot, classifying margin cushion bands (`25%` / `10%`), normalizing `$LEDGER-` tags and `Cushion` scales, and formatting Margin Outlook & What-If overlays (`PLAN.md` T05).
public enum AccountProjection: Sendable {
    public static let ledgerPrefix = "$LEDGER-"

    // MARK: - `$LEDGER-` and `Cushion` Normalization

    /// Strips IB Gateway 10.47+'s optional `"$LEDGER-"` prefix from per-currency account value keys (`IB-INTERFACES.md` §3, §4.5 #39, `acct-system.md` line 208).
    public static func normalizeIBTagKey(_ rawKey: String) -> String {
        let trimmed = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.uppercased().hasPrefix(ledgerPrefix) {
            return String(trimmed.dropFirst(ledgerPrefix.count))
        }
        return trimmed
    }

    /// Computes margin cushion strictly from `ExcessLiquidity / NetLiquidation`, never showing IB's rounded `Cushion` field (`GATEWAY-FACTS.md` §Account).
    public static func computeCushion(
        excessLiquidity: Double,
        netLiquidation: Double
    ) -> Double {
        guard excessLiquidity.isFinite, netLiquidation.isFinite, netLiquidation > 0 else {
            return 0.0
        }
        return PortfolioCalculator.cleanDecimal(excessLiquidity / netLiquidation, decimals: 6)
    }

    /// Computes margin cushion strictly from `ExcessLiquidity / NetLiquidation` whenever those figures are known (`GATEWAY-FACTS.md` §Account), falling back to fraction normalization only when called without balances.
    public static func normalizeCushion(
        _ rawValue: Double,
        excessLiquidity: Double? = nil,
        netLiquidation: Double? = nil
    ) -> Double {
        if let ex = excessLiquidity, let nl = netLiquidation, ex.isFinite, nl.isFinite, nl > 0 {
            return computeCushion(excessLiquidity: ex, netLiquidation: nl)
        }
        guard rawValue.isFinite else { return 0.0 }
        if abs(rawValue) > 1.0 + 1e-6 {
            return PortfolioCalculator.cleanDecimal(rawValue / 100.0, decimals: 6)
        }
        return PortfolioCalculator.cleanDecimal(rawValue, decimals: 6)
    }

    /// Builds a normalized `AccountFigures` snapshot (plus `isAccountReady`) from raw IB `AccountSummary` and `AccountValue` rows, handling `$LEDGER-` prefixes, `BASE` vs `USD` totals, `-S` segment keys, `Leverage-S`, and `Cushion` scaling (`IB-INTERFACES.md` §2.6, §3, §4.5).
    public static func normalizeIBAccountTags(
        accountId: AccountNumber,
        mode: AccountMode? = nil,
        tags: [RawIBAccountTagValue],
        livePnL: LiveAccountPnLUpdate? = nil,
        postExpirationLabel: String? = nil,
        postExpirationDate: TradeDate? = nil,
        asOfLabel: String? = nil,
        asOfMinuteET: Int? = nil,
        asOfTimestamp: Date? = nil
    ) throws(DomainScopeError) -> (figures: AccountFigures, isAccountReady: Bool) {
        struct StoredValue {
            let text: String
            let currencyPriority: Int
        }

        var map: [String: StoredValue] = [:]
        var resolvedAsOf = asOfLabel
        var resolvedAsOfMinuteET = asOfMinuteET
        var resolvedAsOfTimestamp = asOfTimestamp
        var isAccountReady = true

        for entry in tags {
            let cleanKey = normalizeIBTagKey(entry.key)
            guard !cleanKey.isEmpty else { continue }
            // Skip `-C` commodities/futures segment tags (`RULES.md` Rule 4, `acct-system.md`).
            if cleanKey.uppercased().hasSuffix("-C") {
                continue
            }

            let cleanCurrency = entry.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let cleanValue = entry.value.trimmingCharacters(in: .whitespacesAndNewlines)

            if cleanKey.caseInsensitiveCompare("AccountReady") == .orderedSame {
                if cleanValue.caseInsensitiveCompare("false") == .orderedSame || cleanValue == "0" {
                    isAccountReady = false
                } else if cleanValue.caseInsensitiveCompare("true") == .orderedSame || cleanValue == "1" {
                    isAccountReady = true
                }
                continue
            }

            if cleanKey.caseInsensitiveCompare("AccountUpdateTime") == .orderedSame
                || cleanKey.caseInsensitiveCompare("UpdateAccountTime") == .orderedSame {
                if let parsed = KeelLabelRawParser.parseTimeToken(cleanValue) {
                    if resolvedAsOf == nil {
                        resolvedAsOf = parsed.formattedLabel
                    }
                    if resolvedAsOfMinuteET == nil {
                        resolvedAsOfMinuteET = parsed.minuteET
                    }
                    if resolvedAsOfTimestamp == nil, let ts = parsed.timestamp {
                        resolvedAsOfTimestamp = ts
                    }
                } else if resolvedAsOf == nil, let formatted = formatIBTimeToken(cleanValue) {
                    resolvedAsOf = formatted
                }
                continue
            }

            // If NetLiquidation explicitly reports a non-USD base currency, enforce USD-only scope.
            if (cleanKey.caseInsensitiveCompare("NetLiquidation") == .orderedSame
                || cleanKey.caseInsensitiveCompare("NetLiquidation-S") == .orderedSame),
               !cleanCurrency.isEmpty,
               cleanCurrency != "USD",
               cleanCurrency != "BASE" {
                throw .unsupportedCurrency(cleanCurrency)
            }

            // Ignore foreign per-currency ledger rows; prefer `BASE` (priority 2) over `USD` (priority 1) over empty currency (priority 0) so `BASE` + `USD` ledger pairs are never double-counted (`acct-system.md` line 432).
            let priority: Int
            switch cleanCurrency {
            case "BASE":
                priority = 2
            case "USD":
                priority = 1
            case "":
                priority = 0
            default:
                continue
            }

            let canonicalLookupKey = cleanKey.uppercased()
            if let existing = map[canonicalLookupKey], existing.currencyPriority > priority {
                continue
            }
            map[canonicalLookupKey] = StoredValue(text: cleanValue, currencyPriority: priority)
        }

        func doubleValue(_ keys: String...) -> Double? {
            for key in keys {
                if let stored = map[key.uppercased()], let parsed = Double(stored.text), parsed.isFinite {
                    return parsed
                }
            }
            return nil
        }

        func intValue(_ keys: String...) -> Int? {
            for key in keys {
                if let stored = map[key.uppercased()] {
                    if let parsedInt = Int(stored.text) {
                        return parsedInt
                    }
                    if let parsedDouble = Double(stored.text), parsedDouble.isFinite {
                        return Int(parsedDouble.rounded())
                    }
                }
            }
            return nil
        }

        func stringValue(_ keys: String...) -> String? {
            for key in keys {
                if let stored = map[key.uppercased()], !stored.text.isEmpty {
                    return stored.text
                }
            }
            return nil
        }

        let netLiq = doubleValue("NetLiquidation", "NetLiquidation-S", "NetLiquidationByCurrency") ?? 0.0
        let cash = doubleValue("TotalCashValue", "TotalCashValue-S", "TotalCashBalance", "CashBalance") ?? 0.0
        let stockMV = doubleValue("StockMarketValue") ?? 0.0
        let optionMV = doubleValue("OptionMarketValue") ?? 0.0
        let initMargin = doubleValue("InitMarginReq", "InitMarginReq-S") ?? 0.0
        let maintMargin = doubleValue("MaintMarginReq", "MaintMarginReq-S") ?? 0.0
        let excessLiq = doubleValue("ExcessLiquidity", "ExcessLiquidity-S") ?? (netLiq - maintMargin)
        let availFunds = doubleValue("AvailableFunds", "AvailableFunds-S") ?? (netLiq - initMargin)
        let equityLoan = doubleValue("EquityWithLoanValue", "EquityWithLoanValue-S") ?? netLiq
        // IB says what an account can buy for. Without its word a cash account has what is available, and nothing is invented beyond that.
        let buyingPower = doubleValue("BuyingPower") ?? max(0.0, availFunds)
        let sma = doubleValue("SMA", "SMA-S") ?? 0.0
        let accruedDiv = doubleValue("AccruedDividend", "AccruedDividend-S") ?? 0.0
        let accruedInt = doubleValue("AccruedCash", "AccruedCash-S") ?? 0.0

        let leverage: Double
        if let directLev = doubleValue("Leverage", "Leverage-S") {
            leverage = PortfolioCalculator.cleanDecimal(directLev, decimals: 2)
        } else if let gpv = doubleValue("GrossPositionValue", "GrossPositionValue-S"), netLiq > 0 {
            leverage = PortfolioCalculator.cleanDecimal(gpv / netLiq, decimals: 2)
        } else if netLiq > 0 {
            leverage = PortfolioCalculator.cleanDecimal((abs(stockMV) + abs(optionMV)) / netLiq, decimals: 2)
        } else {
            leverage = 0.0
        }

        let cushion = computeCushion(excessLiquidity: excessLiq, netLiquidation: netLiq)

        let dayTrades = intValue("DayTradesRemaining") ?? -1
        var dayTradesWindow: [Int] = []
        for offset in 1...4 {
            if let v = intValue("DayTradesRemainingT+\(offset)") {
                dayTradesWindow.append(v)
            }
        }

        let dayPnL = sanitizeIBPnL(livePnL?.dayPnL) ?? 0.0
        let unrealized = sanitizeIBPnL(livePnL?.unrealizedPnL)
            ?? doubleValue("UnrealizedPnL")
            ?? 0.0
        let realized = sanitizeIBPnL(livePnL?.realizedPnL)
            ?? doubleValue("RealizedPnL")
            ?? 0.0

        let lookAhead: MarginLookAhead?
        let laInit = doubleValue("LookAheadInitMarginReq", "LookAheadInitMarginReq-S")
        let laMaint = doubleValue("LookAheadMaintMarginReq", "LookAheadMaintMarginReq-S")
        let laExcess = doubleValue("LookAheadExcessLiquidity", "LookAheadExcessLiquidity-S")
        let laAvail = doubleValue("LookAheadAvailableFunds", "LookAheadAvailableFunds-S")
        if laInit != nil || laMaint != nil || laExcess != nil || laAvail != nil {
            // Without a time, or with a bare 0, IBKR has not said when: no time is made up (`A75`).
            let rawNext = stringValue("LookAheadNextChange").flatMap { Double($0) == 0 ? nil : $0 }
            let parsedNext = rawNext.flatMap(KeelLabelRawParser.parseTimeToken)
            let formattedAt = parsedNext?.formattedLabel ?? rawNext.flatMap(formatIBTimeToken)
            let laMinute = parsedNext?.minuteET ?? formattedAt.flatMap(KeelLabelRawParser.parseMinuteET)
            lookAhead = MarginLookAhead(
                atLabel: formattedAt,
                atMinute: laMinute,
                atTimestamp: parsedNext?.timestamp,
                initialMargin: laInit,
                maintenanceMargin: laMaint,
                excessLiquidity: laExcess,
                availableFunds: laAvail
            )
        } else {
            lookAhead = nil
        }

        let postExpiration: PostExpirationOutlook?
        let peMargin = doubleValue("PostExpirationMargin", "PostExpirationMargin-S")
        let peExcess = doubleValue("PostExpirationExcess", "PostExpirationExcess-S")
        // Without an option that expires IBKR sends zeros: that is no figure (`A116`).
        if let postExpirationLabel, peMargin != nil || peExcess != nil {
            postExpiration = PostExpirationOutlook(
                expiryLabel: postExpirationLabel,
                expiryDate: postExpirationDate,
                margin: peMargin,
                excessLiquidity: peExcess
            )
        } else {
            postExpiration = nil
        }

        let figures = try AccountFigures(
            accountId: accountId,
            mode: mode,
            currency: "USD",
            netLiquidation: netLiq,
            dayPnL: dayPnL,
            unrealizedPnL: unrealized,
            realizedPnL: realized,
            excessLiquidity: excessLiq,
            buyingPower: buyingPower,
            initialMargin: initMargin,
            maintenanceMargin: maintMargin,
            cash: cash,
            stockMarketValue: stockMV,
            optionMarketValue: optionMV,
            equityWithLoan: equityLoan,
            availableFunds: availFunds,
            leverage: leverage,
            accruedDividends: accruedDiv,
            accruedInterest: accruedInt,
            sma: sma,
            cushion: cushion,
            dayTradesRemaining: dayTrades,
            dayTradesRemainingWindow: dayTradesWindow,
            asOfLabel: resolvedAsOf,
            asOfMinuteET: resolvedAsOfMinuteET,
            asOfTimestamp: resolvedAsOfTimestamp,
            lookAhead: lookAhead,
            postExpiration: postExpiration
        )
        var missing: Set<AccountFigureId> = []
        if doubleValue("BuyingPower") == nil { missing.insert(.buyingPower) }
        if doubleValue("ExcessLiquidity", "ExcessLiquidity-S") == nil { missing.insert(.excessLiquidity) }
        // -1 is IBKR's word for "as many as you like"; without the tag nobody has said anything.
        if intValue("DayTradesRemaining") == nil { missing.insert(.dayTradesLeft) }
        if doubleValue("SMA", "SMA-S") == nil { missing.insert(.sma) }
        if doubleValue("StockMarketValue") == nil { missing.insert(.stockValue) }
        if doubleValue("OptionMarketValue") == nil { missing.insert(.optionValue) }
        if doubleValue("AccruedDividend", "AccruedDividend-S") == nil { missing.insert(.accruedDividends) }
        if doubleValue("TotalCashValue", "TotalCashValue-S", "TotalCashBalance", "CashBalance") == nil { missing.insert(.cash) }
        if doubleValue("InitMarginReq", "InitMarginReq-S") == nil { missing.insert(.initialMargin) }
        if doubleValue("MaintMarginReq", "MaintMarginReq-S") == nil { missing.insert(.maintenanceMargin) }
        if sanitizeIBPnL(livePnL?.dayPnL) == nil { missing.insert(.dayPnL) }
        if sanitizeIBPnL(livePnL?.unrealizedPnL) == nil, doubleValue("UnrealizedPnL") == nil { missing.insert(.unrealizedPnL) }
        if sanitizeIBPnL(livePnL?.realizedPnL) == nil, doubleValue("RealizedPnL") == nil { missing.insert(.realizedPnL) }
        return (figures: figures.marked(missing: missing, isAccountReady: isAccountReady), isAccountReady: isAccountReady)
    }

    // MARK: - Live P&L Merge onto 3-Minute `asOf` Snapshot

    /// Merges live `reqPnL` or live `PositionRow` daily P&L onto a 3-minute `asOf` `AccountFigures` snapshot (`DATA-KIT.md` `KD.account`, `keel-data.js` line 1134).
    /// All 3-minute balance figures (`netLiquidation`, `excessLiquidity`, `buyingPower`, margins, `asOfLabel`) stay fixed at the `asOf` snapshot; only `dayPnL`, `unrealizedPnL`, and (when sent by `reqPnL`) `realizedPnL` move live.
    public static func mergingLivePnL(
        snapshot: AccountFigures,
        livePnL: LiveAccountPnLUpdate? = nil,
        positionRows: [PositionRow]? = nil
    ) -> AccountFigures {
        let resolvedDay: Double
        let resolvedUnrealized: Double
        let resolvedRealized: Double
        // Without a day's result in the snapshot its unrealized figure is IBKR's own and holds the day already: nothing is added to it.
        let isDayInSnapshot = !snapshot.missing.contains(.dayPnL)
        var isDayKnown = isDayInSnapshot

        if let liveDay = sanitizeIBPnL(livePnL?.dayPnL) {
            resolvedDay = PortfolioCalculator.cleanDecimal(liveDay, decimals: 2)
            let deltaFromSnapshot = PortfolioCalculator.subtractMoney(resolvedDay, snapshot.dayPnL)
            if let liveUnr = sanitizeIBPnL(livePnL?.unrealizedPnL) {
                resolvedUnrealized = PortfolioCalculator.cleanDecimal(liveUnr, decimals: 2)
            } else {
                resolvedUnrealized = isDayInSnapshot ? PortfolioCalculator.addMoney(snapshot.unrealizedPnL, deltaFromSnapshot) : snapshot.unrealizedPnL
            }
            isDayKnown = true
            resolvedRealized = sanitizeIBPnL(livePnL?.realizedPnL)
                .map { PortfolioCalculator.cleanDecimal($0, decimals: 2) }
                ?? snapshot.realizedPnL
        } else if let positionRows, let sum = dayPnL(ofRows: positionRows, snapshot: snapshot, livePnL: livePnL) {
            let delta = PortfolioCalculator.subtractMoney(sum, snapshot.dayPnL)
            resolvedDay = sum
            resolvedUnrealized = isDayInSnapshot ? PortfolioCalculator.addMoney(snapshot.unrealizedPnL, delta) : snapshot.unrealizedPnL
            isDayKnown = true
            resolvedRealized = sanitizeIBPnL(livePnL?.realizedPnL)
                .map { PortfolioCalculator.cleanDecimal($0, decimals: 2) }
                ?? snapshot.realizedPnL
        } else {
            resolvedDay = snapshot.dayPnL
            resolvedUnrealized = sanitizeIBPnL(livePnL?.unrealizedPnL)
                .map { PortfolioCalculator.cleanDecimal($0, decimals: 2) }
                ?? snapshot.unrealizedPnL
            resolvedRealized = sanitizeIBPnL(livePnL?.realizedPnL)
                .map { PortfolioCalculator.cleanDecimal($0, decimals: 2) }
                ?? snapshot.realizedPnL
        }

        var missing = snapshot.missing
        if isDayKnown { missing.remove(.dayPnL) }
        if sanitizeIBPnL(livePnL?.unrealizedPnL) != nil { missing.remove(.unrealizedPnL) }
        if sanitizeIBPnL(livePnL?.realizedPnL) != nil { missing.remove(.realizedPnL) }

        if resolvedDay == snapshot.dayPnL
            && missing == snapshot.missing
            && resolvedUnrealized == snapshot.unrealizedPnL
            && resolvedRealized == snapshot.realizedPnL {
            return snapshot
        }

        return (try? AccountFigures(
            accountId: snapshot.accountId,
            mode: snapshot.mode,
            currency: snapshot.currency,
            netLiquidation: snapshot.netLiquidation,
            dayPnL: resolvedDay,
            unrealizedPnL: resolvedUnrealized,
            realizedPnL: resolvedRealized,
            excessLiquidity: snapshot.excessLiquidity,
            buyingPower: snapshot.buyingPower,
            initialMargin: snapshot.initialMargin,
            maintenanceMargin: snapshot.maintenanceMargin,
            cash: snapshot.cash,
            stockMarketValue: snapshot.stockMarketValue,
            optionMarketValue: snapshot.optionMarketValue,
            equityWithLoan: snapshot.equityWithLoan,
            availableFunds: snapshot.availableFunds,
            leverage: snapshot.leverage,
            accruedDividends: snapshot.accruedDividends,
            accruedInterest: snapshot.accruedInterest,
            sma: snapshot.sma,
            cushion: snapshot.computedCushion,
            dayTradesRemaining: snapshot.dayTradesRemaining,
            dayTradesRemainingWindow: snapshot.dayTradesRemainingWindow,
            asOfLabel: snapshot.asOfLabel,
            asOfMinuteET: snapshot.asOfMinuteET,
            asOfTimestamp: snapshot.asOfTimestamp,
            lookAhead: snapshot.lookAhead,
            postExpiration: snapshot.postExpiration
        ).marked(missing: missing, isAccountReady: snapshot.isAccountReady)) ?? snapshot
    }

    /// What the rows make together stands for the day of the account only while every row has its figure and nothing was closed today:
    /// the result of what is gone is in no row.
    private static func dayPnL(ofRows rows: [PositionRow], snapshot: AccountFigures, livePnL: LiveAccountPnLUpdate?) -> Double? {
        guard !rows.isEmpty, rows.allSatisfy({ ($0.realizedTodayPnL ?? 0) == 0 }) else { return nil }
        let realized = sanitizeIBPnL(livePnL?.realizedPnL) ?? (snapshot.missing.contains(.realizedPnL) ? nil : snapshot.realizedPnL)
        guard let realized, realized == 0 else { return nil }
        let totals = PortfolioCalculator.totals(for: rows)
        return totals.missing[.dayPnL] == nil ? totals.dayPnL : nil
    }

    // MARK: - Full 18-Figure `AccountView` Projection

    /// Projects `AccountView` (6 hero tiles, 7 detail figures, Margin Outlook, all 18 figures, cushion `25%`/`10%` band, `asOf` stamp, and optional `StressScenario` `"→ ..."` projections) (`PLAN.md` T05, `account.js`).
    public static func project(
        snapshot: AccountFigures,
        livePnL: LiveAccountPnLUpdate? = nil,
        positionRows: [PositionRow]? = nil,
        stressScenario: StressScenario? = nil,
        isConnected: Bool = true,
        lostConnectionAtLabel: String? = nil,
        replayDayLabel: String? = nil,
        isAccountReady: Bool = true
    ) -> AccountView {
        let active = mergingLivePnL(
            snapshot: snapshot,
            livePnL: livePnL,
            positionRows: positionRows
        )
        let isReplay = (replayDayLabel != nil)
        let isAccountReady = isAccountReady && snapshot.isAccountReady
        func lacks(_ id: AccountFigureId) -> Bool { active.missing.contains(id) }
        /// The margin of a moment: not known in a replay, nor without the two figures it is made of.
        let lacksCushion = isReplay || lacks(.excessLiquidity) || lacks(.netLiquidation)
        let isFrozen = !isConnected && !isReplay
        let effectiveScenario = isReplay ? nil : stressScenario

        let nl = active.netLiquidation
        let priorCloseNL = PortfolioCalculator.subtractMoney(nl, active.dayPnL)
        let dayPct: Double? = (!lacks(.dayPnL) && !lacks(.netLiquidation) && nl.isFinite && nl > 0 && abs(priorCloseNL) > 1e-9)
            ? PortfolioCalculator.cleanDecimal((active.dayPnL / priorCloseNL) * 100.0, decimals: 2)
            : nil

        let cushionBand: MarginCushionBand = lacksCushion
            ? .low
            : MarginCushionBand.classify(
                excessLiquidity: active.excessLiquidity,
                netLiquidation: nl
            )
        let rawBarPct = (!lacksCushion && nl > 0 && active.excessLiquidity.isFinite)
            ? (active.excessLiquidity / nl) * 100.0
            : 0.0
        let cushionBarPercent = min(100.0, max(0.0, PortfolioCalculator.cleanDecimal(rawBarPct, decimals: 1)))

        let isMarginLoan = !isReplay && active.isMarginLoan
        let cashCaption = isMarginLoan ? "Cash (margin loan)" : "Cash"
        let asOf = active.asOfLabel ?? "now"

        let stamp: String
        if let replayDayLabel {
            stamp = "As of \(asOf) on \(replayDayLabel). IB keeps no other figures for past days."
        } else if isFrozen {
            if let lostConnectionAtLabel, !lostConnectionAtLabel.isEmpty {
                stamp = "Frozen since \(lostConnectionAtLabel)"
            } else {
                stamp = "Frozen"
            }
        } else if !isAccountReady {
            stamp = AccountView.accountResettingNotice
        } else {
            stamp = "as of \(asOf) \u{00B7} IB updates these about every 3 minutes"
        }

        let laAt = active.lookAhead?.atLabel
        let peLabel: String? = active.postExpiration?.expiryLabel
        let postExpirationTitle = peLabel.map { "After the options expiring \($0)" } ?? "After expiration"

        func scenarioArrow(_ value: Double?, signed: Bool = false) -> String? {
            guard let effectiveScenario, effectiveScenario.isTotalKnown, let value, value.isFinite else { return nil }
            let text = signed ? KeelFormat.signed(value, decimals: 2) : KeelFormat.decimal(value, decimals: 2)
            return "\u{2192} \(effectiveScenario.mark)\(text)"
        }

        let heroNetLiq = AccountFigureEntry(
            id: .netLiquidation,
            caption: "Net liquidation",
            formattedValue: lacks(.netLiquidation) ? KeelFormat.emDash : KeelFormat.decimal(nl, decimals: 2),
            rawValue: lacks(.netLiquidation) ? nil : nl,
            scenarioProjectionText: lacks(.netLiquidation) ? nil : scenarioArrow(effectiveScenario?.netLiquidationAfter),
            helpText: AccountFigureId.netLiquidation.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let heroDay = AccountFigureEntry(
            id: .dayPnL,
            caption: "Day P&L",
            formattedValue: lacks(.dayPnL) ? KeelFormat.emDash : KeelFormat.signed(active.dayPnL, decimals: 2),
            rawValue: lacks(.dayPnL) ? nil : active.dayPnL,
            subtitle: dayPct.map { KeelFormat.percent($0, decimals: 2) },
            scenarioProjectionText: lacks(.dayPnL) ? nil : scenarioArrow(
                effectiveScenario.map { PortfolioCalculator.addMoney(active.dayPnL, $0.totalPnL) },
                signed: true
            ),
            helpText: AccountFigureId.dayPnL.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: true,
            isDimmedWhenFrozen: isFrozen
        )
        let heroUnr = AccountFigureEntry(
            id: .unrealizedPnL,
            caption: "Unrealized",
            formattedValue: lacks(.unrealizedPnL) ? KeelFormat.emDash : KeelFormat.signed(active.unrealizedPnL, decimals: 2),
            rawValue: lacks(.unrealizedPnL) ? nil : active.unrealizedPnL,
            scenarioProjectionText: lacks(.unrealizedPnL) ? nil : scenarioArrow(
                effectiveScenario.map { PortfolioCalculator.addMoney(active.unrealizedPnL, $0.totalPnL) },
                signed: true
            ),
            helpText: AccountFigureId.unrealizedPnL.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: true,
            isDimmedWhenFrozen: isFrozen
        )
        let heroReal = AccountFigureEntry(
            id: .realizedPnL,
            caption: "Realized today",
            formattedValue: lacks(.realizedPnL) ? KeelFormat.emDash : KeelFormat.signed(active.realizedPnL, decimals: 2),
            rawValue: lacks(.realizedPnL) ? nil : active.realizedPnL,
            helpText: AccountFigureId.realizedPnL.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: true
        )
        let heroExcess = AccountFigureEntry(
            id: .excessLiquidity,
            caption: "Excess liquidity",
            formattedValue: isReplay || lacks(.excessLiquidity) ? KeelFormat.emDash : KeelFormat.decimal(active.excessLiquidity, decimals: 2),
            rawValue: isReplay || lacks(.excessLiquidity) ? nil : active.excessLiquidity,
            subtitle: lacksCushion ? nil : cushionBand.label,
            scenarioProjectionText: lacks(.excessLiquidity) ? nil : scenarioArrow(effectiveScenario?.excessLiquidityAfter),
            helpText: AccountFigureId.excessLiquidity.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel) + " Click for the margin outlook.",
            isLivePnL: false
        )
        let heroBP = AccountFigureEntry(
            id: .buyingPower,
            caption: "Buying power",
            formattedValue: isReplay || lacks(.buyingPower) ? KeelFormat.emDash : KeelFormat.decimal(active.buyingPower, decimals: 2),
            rawValue: isReplay || lacks(.buyingPower) ? nil : active.buyingPower,
            scenarioProjectionText: lacks(.buyingPower) ? nil : scenarioArrow(effectiveScenario?.buyingPowerAfter),
            helpText: AccountFigureId.buyingPower.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel) + " Click for the margin outlook.",
            isLivePnL: false
        )

        let heroTiles = [heroNetLiq, heroDay, heroUnr, heroReal, heroExcess, heroBP]

        let detailCash = AccountFigureEntry(
            id: .cash,
            caption: cashCaption,
            formattedValue: isReplay || lacks(.cash) ? KeelFormat.emDash : KeelFormat.decimal(active.cash, decimals: 2),
            rawValue: isReplay || lacks(.cash) ? nil : active.cash,
            helpText: AccountFigureId.cash.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let detailStock = AccountFigureEntry(
            id: .stockValue,
            caption: "Stock value",
            formattedValue: lacks(.stockValue) ? KeelFormat.emDash : KeelFormat.decimal(active.stockMarketValue, decimals: 2),
            rawValue: lacks(.stockValue) ? nil : active.stockMarketValue,
            helpText: AccountFigureId.stockValue.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let detailOption = AccountFigureEntry(
            id: .optionValue,
            caption: "Option value",
            formattedValue: lacks(.optionValue) ? KeelFormat.emDash : KeelFormat.decimal(active.optionMarketValue, decimals: 2),
            rawValue: lacks(.optionValue) ? nil : active.optionMarketValue,
            helpText: AccountFigureId.optionValue.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let detailIM = AccountFigureEntry(
            id: .initialMargin,
            caption: "Initial margin",
            formattedValue: isReplay || lacks(.initialMargin) ? KeelFormat.emDash : KeelFormat.decimal(active.initialMargin, decimals: 2),
            rawValue: isReplay || lacks(.initialMargin) ? nil : active.initialMargin,
            helpText: AccountFigureId.initialMargin.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let detailMM = AccountFigureEntry(
            id: .maintenanceMargin,
            caption: "Maintenance margin",
            formattedValue: isReplay || lacks(.maintenanceMargin) ? KeelFormat.emDash : KeelFormat.decimal(active.maintenanceMargin, decimals: 2),
            rawValue: isReplay || lacks(.maintenanceMargin) ? nil : active.maintenanceMargin,
            helpText: AccountFigureId.maintenanceMargin.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let detailLev = AccountFigureEntry(
            id: .leverage,
            caption: "Leverage",
            formattedValue: isReplay ? KeelFormat.emDash : KeelFormat.leverage(active.leverage, decimals: 2),
            rawValue: isReplay ? nil : active.leverage,
            helpText: AccountFigureId.leverage.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let detailDiv = AccountFigureEntry(
            id: .accruedDividends,
            caption: "Accrued dividends",
            formattedValue: isReplay || lacks(.accruedDividends) ? KeelFormat.emDash : KeelFormat.decimal(active.accruedDividends, decimals: 2),
            rawValue: isReplay || lacks(.accruedDividends) ? nil : active.accruedDividends,
            helpText: AccountFigureId.accruedDividends.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )

        let detailItems = [detailCash, detailStock, detailOption, detailIM, detailMM, detailLev, detailDiv]

        let normalizedCushion = computeCushion(excessLiquidity: active.excessLiquidity, netLiquidation: nl)
        let cushionPctText = lacksCushion
            ? KeelFormat.emDash
            : KeelFormat.decimal(normalizedCushion * 100.0, decimals: 1) + "%"
        let smaText = isReplay || lacks(.sma)
            ? KeelFormat.emDash
            : KeelFormat.decimal(active.sma, decimals: 2)
        let lacksDayTrades = isReplay || lacks(.dayTradesLeft)
        let dayTradesText: String? = lacksDayTrades
            ? nil
            : active.dayTradesRemaining >= 0 ? String(active.dayTradesRemaining) : AccountView.unlimitedDayTrades
        let upcomingTrades: [Int]
        if lacksDayTrades || active.dayTradesRemaining < 0 {
            upcomingTrades = []
        } else if !active.dayTradesRemainingWindow.isEmpty {
            upcomingTrades = Array(active.dayTradesRemainingWindow.prefix(4))
        } else {
            upcomingTrades = Array(repeating: active.dayTradesRemaining, count: 4)
        }

        let effectiveLookAhead = isReplay ? nil : active.lookAhead
        let effectivePostExpiration = isReplay ? nil : active.postExpiration

        let entrySMA = AccountFigureEntry(
            id: .sma,
            caption: "SMA",
            formattedValue: smaText,
            rawValue: isReplay || lacks(.sma) ? nil : active.sma,
            helpText: AccountFigureId.sma.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let entryCushion = AccountFigureEntry(
            id: .cushion,
            caption: "Cushion",
            formattedValue: cushionPctText,
            rawValue: lacksCushion ? nil : normalizedCushion,
            subtitle: lacksCushion ? nil : cushionBand.label,
            helpText: AccountFigureId.cushion.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let entryDayTrades = AccountFigureEntry(
            id: .dayTradesLeft,
            caption: "Day trades left",
            formattedValue: dayTradesText ?? KeelFormat.emDash,
            rawValue: dayTradesText == nil ? nil : Double(active.dayTradesRemaining),
            helpText: AccountFigureId.dayTradesLeft.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let entryLookAhead = AccountFigureEntry(
            id: .lookAhead,
            caption: "Next margin change (IB look-ahead)",
            formattedValue: KeelFormat.decimal(effectiveLookAhead?.excessLiquidity, decimals: 2),
            rawValue: effectiveLookAhead?.excessLiquidity,
            subtitle: effectiveLookAhead?.atLabel.map { "at \($0) ET" },
            helpText: AccountFigureId.lookAhead.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )
        let entryPostExp = AccountFigureEntry(
            id: .postExpiration,
            caption: postExpirationTitle,
            formattedValue: KeelFormat.decimal(effectivePostExpiration?.excessLiquidity, decimals: 2),
            rawValue: effectivePostExpiration?.excessLiquidity,
            helpText: AccountFigureId.postExpiration.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            isLivePnL: false
        )

        let byId: [AccountFigureId: AccountFigureEntry] = [
            .netLiquidation: heroNetLiq,
            .dayPnL: heroDay,
            .unrealizedPnL: heroUnr,
            .realizedPnL: heroReal,
            .excessLiquidity: heroExcess,
            .buyingPower: heroBP,
            .initialMargin: detailIM,
            .maintenanceMargin: detailMM,
            .cash: detailCash,
            .stockValue: detailStock,
            .optionValue: detailOption,
            .leverage: detailLev,
            .accruedDividends: detailDiv,
            .sma: entrySMA,
            .cushion: entryCushion,
            .dayTradesLeft: entryDayTrades,
            .lookAhead: entryLookAhead,
            .postExpiration: entryPostExp
        ]
        let allFigures = AccountFigureId.allCases.compactMap { byId[$0] }

        let outlook = MarginOutlookView(
            lookAheadTitle: "Next margin change (IB look-ahead)",
            lookAheadWhenLabel: effectiveLookAhead?.atLabel.map { "at \($0) ET" } ?? "",
            lookAheadInitialMarginText: KeelFormat.decimal(effectiveLookAhead?.initialMargin, decimals: 2),
            lookAheadMaintenanceMarginText: KeelFormat.decimal(effectiveLookAhead?.maintenanceMargin, decimals: 2),
            lookAheadExcessLiquidityText: KeelFormat.decimal(effectiveLookAhead?.excessLiquidity, decimals: 2),
            lookAheadAvailableFundsText: KeelFormat.decimal(effectiveLookAhead?.availableFunds, decimals: 2),
            lookAheadHelpText: AccountFigureId.lookAhead.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            postExpirationTitle: postExpirationTitle,
            postExpirationMarginText: KeelFormat.decimal(effectivePostExpiration?.margin, decimals: 2),
            postExpirationExcessLiquidityText: KeelFormat.decimal(effectivePostExpiration?.excessLiquidity, decimals: 2),
            postExpirationHelpText: AccountFigureId.postExpiration.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            cushionText: cushionPctText,
            cushionBand: cushionBand,
            cushionHelpText: AccountFigureId.cushion.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            smaText: smaText,
            smaHelpText: AccountFigureId.sma.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            dayTradesTodayText: dayTradesText,
            upcomingDayTrades: upcomingTrades,
            dayTradesHelpText: AccountFigureId.dayTradesLeft.helpText(lookAheadAtLabel: laAt, postExpirationLabel: peLabel),
            freshnessStamp: "Updated by IB about every 3 minutes \u{00B7} as of \(asOf)"
        )

        return AccountView(
            figures: active,
            dayPnLPercent: dayPct,
            cushionBand: cushionBand,
            cushionBarPercent: cushionBarPercent,
            isMarginLoan: isMarginLoan,
            cashCaption: cashCaption,
            isFrozen: isFrozen,
            isReplay: isReplay,
            isAccountReady: isAccountReady,
            freshnessStamp: stamp,
            heroTiles: heroTiles,
            detailItems: detailItems,
            allFigures: allFigures,
            marginOutlook: outlook
        )
    }

    // MARK: - Internal Helpers

    private static func sanitizeIBPnL(_ value: Double?) -> Double? {
        guard let value,
              value.isFinite,
              abs(value) < Double.greatestFiniteMagnitude / 2 else {
            return nil
        }
        return value
    }

    private static func formatIBTimeToken(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.uppercased().hasSuffix("AM") || trimmed.uppercased().hasSuffix("PM") {
            return trimmed
        }
        // "HH:MM" or "HH:MM:SS" (`gateway-193.json`: "10:19" or "16:00").
        let colonParts = trimmed.split(separator: ":")
        if (colonParts.count == 2 || colonParts.count == 3),
           let hour = Int(colonParts[0]),
           let minute = Int(colonParts[1]),
           (0...23).contains(hour),
           (0...59).contains(minute) {
            return KeelFormat.timeOfDay(minute: hour * 60 + minute)
        }
        // 10-digit Unix epoch seconds (`LookAheadNextChange`).
        if trimmed.count >= 9,
           trimmed.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }),
           let epoch = TimeInterval(trimmed),
           epoch > 1_000_000_000 {
            let wall = EasternWallTime(date: Date(timeIntervalSince1970: epoch))
            return KeelFormat.timeOfDay(minute: wall.minuteOfDay)
        }
        return trimmed
    }
}
