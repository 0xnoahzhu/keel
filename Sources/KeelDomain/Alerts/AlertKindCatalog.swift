import Foundation

// MARK: - Alert Groups, Kind IDs, Families & Field Specs

/// Section groups in the `New Alert` sheet (`ALERTS2.md`, `alertwin.js` `GROUPS`).
public enum AlertGroupId: String, Sendable, Hashable, Codable, CaseIterable {
    case myPosition = "pos"
    case option = "opt"
    case account = "acct"
    case price = "price"
    case today = "today"
    case fastMove = "fast"
    case volume = "volume"
    case indicators = "ind"
    case events = "events"

    public var title: String {
        switch self {
        case .myPosition: return "My Position"
        case .option: return "Option"
        case .account: return "Account"
        case .price: return "Price"
        case .today: return "Today"
        case .fastMove: return "Fast Move"
        case .volume: return "Volume"
        case .indicators: return "Indicators"
        case .events: return "Events"
        }
    }
}

/// Every selectable alert kind in `ALERTS2.md` / `alertwin.js` (`44` individual items paired into `33` grid cells).
public enum AlertKindId: String, Sendable, Hashable, Codable, CaseIterable {
    // Price (5 kinds -> 3 grid cells)
    case risesAbove = "up"
    case fallsBelow = "down"
    case bidRisesAbove = "bid"
    case askFallsBelow = "ask"
    case entersRange = "range"

    // Today (5 kinds -> 3 grid cells)
    case upMoreThanPct = "upPct"
    case downMoreThanPct = "dnPct"
    case breaksTodayHigh = "hi"
    case breaksTodayLow = "lo"
    case crossesPreviousClose = "prev"

    // Fast Move (4 kinds -> 2 grid cells)
    case fastRise = "fastUp"
    case fastFall = "fastDn"
    case pullbackFromHigh = "pull"
    case bounceFromLow = "bounce"

    // Volume (5 kinds -> 4 grid cells)
    case volumeAbove = "vol"
    case usualFiveMinVolume = "vol2x"
    case turnoverAbove = "turn"
    case bidSizeAbove = "bidSz"
    case askSizeAbove = "askSz"

    // Indicators (6 kinds -> 6 grid cells)
    case movingAverage = "ma"
    case exponentialMovingAverage = "ema"
    case rsi = "rsi"
    case macd = "macd"
    case bollinger = "boll"
    case kdj = "kdj"

    // My Position (5 kinds -> 4 grid cells)
    case backToMyCost = "cost"
    case positionPnLAbove = "pnlUp"
    case positionPnLBelow = "pnlDn"
    case nearMyStop = "stop"
    case losesMoreThanToday = "lose"

    // Option (8 kinds -> 6 grid cells)
    case stockNearStrike = "strike"
    case stockCrossesBreakeven = "be"
    case deltaBeyond = "delta"
    case impliedVolAbove = "ivUp"
    case impliedVolBelow = "ivDn"
    case daysBeforeExpiry = "expiry"
    case optionPriceAbove = "oUp"
    case optionPriceBelow = "oDn"

    // Account (3 kinds -> 2 grid cells)
    case accountDayPnLAbove = "aUp"
    case accountDayPnLBelow = "aDn"
    case marginCushionBelow = "cushion"

    // Events (3 kinds -> 3 grid cells)
    case haltedOrResumed = "halt"
    case newHeadline = "news"
    case reminderAtTime = "time"

    /// True for option-group conditions that evaluate the option contract's own quote, greeks, or expiration rather than the underlying stock (`ALERTS2.md` §Sentences, `ALERTS.md` §5).
    public var watchesOptionContract: Bool {
        switch self {
        case .deltaBeyond,
             .impliedVolAbove,
             .impliedVolBelow,
             .daysBeforeExpiry,
             .optionPriceAbove,
             .optionPriceBelow:
            return true
        default:
            return false
        }
    }
}

extension AlertKindId {
    /// Conditions on what only a stock or an ETF has: a bid and an ask, shares that change hands, halts, and headlines. An index is a
    /// number that IB calculates, and none of them can ever come true on it.
    var needsTrading: Bool {
        switch self {
        case .bidRisesAbove, .askFallsBelow, .volumeAbove, .usualFiveMinVolume, .turnoverAbove, .bidSizeAbove, .askSizeAbove,
             .haltedOrResumed, .newHeadline:
            return true
        default:
            return false
        }
    }

    /// Conditions on the numbers of a position: without the position there is nothing to measure.
    var needsPosition: Bool {
        switch self {
        case .backToMyCost, .positionPnLAbove, .positionPnLBelow, .nearMyStop, .losesMoreThanToday:
            return true
        default:
            return false
        }
    }
}

/// Evaluation family governing re-arm bands, quiet windows, and repeat restrictions (`ALERTS.md` §3.3, `ALERT-CONDITIONS.md`).
public enum AlertConditionFamily: String, Sendable, Hashable, Codable, CaseIterable {
    case priceLevel
    case priceCross
    case priceRange
    case dayExtreme
    case dayMove
    case fastMove
    case pullback
    case cumulativeVolume
    case usualSlotVolume
    case bookSize
    case indicator
    case nearStrike
    case delta
    case impliedVolatility
    case expiry
    case pnl
    case cushion
    case halt
    case news
    case reminder
}

/// IB Gateway data provenance status from `ALERT-CONDITIONS.md` and `ALERTS.md` §4.1.
public enum AlertIBDataStatus: String, Sendable, Hashable, Codable, CaseIterable {
    case seen
    case computedByKeel
    case documentedUntested

    public var untestedDisclosure: String? {
        self == .documentedUntested ? "IB documents this; Keel has not seen it work yet." : nil
    }
}

/// Choice item for an inline pop-up token in the alert sentence (`alertwin.js`).
public struct AlertPickerOption: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String

    public init(id: String, label: String) {
        self.id = id
        self.label = label
    }
}

/// Schema for one editable inline token (`number` with stepper or `picker` pop-up) in an alert sentence (`alertwin.js`).
public enum AlertFieldSpec: Sendable, Hashable, Codable {
    case number(
        step: Double,
        decimals: Int,
        minimum: Double? = nil,
        maximum: Double? = nil,
        suffix: String = "",
        isUSD: Bool = false,
        isCompactBig: Bool = false,
        isSigned: Bool = false
    )
    case picker(options: [AlertPickerOption])

    /// Formats a numeric value using the exact rules of `alertwin.js` `fmtV` (`U+2212` minus, `$35B`, `180M`, `$8,000`).
    public func formatNumber(_ value: Double) -> String {
        guard case .number(_, let decimals, _, _, _, let isUSD, let isCompactBig, let isSigned) = self else {
            return KeelFormat.decimal(value, decimals: 2)
        }
        if isUSD && isCompactBig {
            return "$" + AlertKindCatalog.formatBigMagnitude(abs(value))
        }
        if isCompactBig {
            return AlertKindCatalog.formatBigMagnitude(abs(value))
        }
        if isUSD {
            let prefix = value < 0 ? KeelFormat.minusSign : ""
            return prefix + "$" + KeelFormat.decimal(abs(value), decimals: 0)
        }
        if isSigned {
            let prefix = value < 0 ? KeelFormat.minusSign : ""
            return prefix + KeelFormat.decimal(abs(value), decimals: decimals)
        }
        return KeelFormat.decimal(value, decimals: decimals)
    }

    /// Parses user-typed inline text (`"$35B"`, `"180M"`, `"1.5k"`, `"−2,500"`, `"5%"`, `"7 days"`), returning `nil` if invalid or out of bounds (`alertwin.js` `parseV`).
    public func parseNumber(_ rawText: String) -> Double? {
        guard case .number(_, _, let minimum, let maximum, _, _, _, _) = self else {
            return nil
        }
        var cleaned = KeelFormat.normalizeMinus(rawText)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip trailing "day" / "days"
        let lower = cleaned.lowercased()
        if lower.hasSuffix("days") {
            cleaned = String(cleaned.dropLast(4)).trimmingCharacters(in: .whitespaces)
        } else if lower.hasSuffix("day") {
            cleaned = String(cleaned.dropLast(3)).trimmingCharacters(in: .whitespaces)
        }
        // Strip currency, comma, percent, whitespace, and multiplication sign
        let strippedChars: Set<Character> = ["$", ",", "%", " ", "\t", "\u{00D7}", "+"]
        cleaned.removeAll(where: { strippedChars.contains($0) })

        var multiplier = 1.0
        if let lastChar = cleaned.last {
            switch lastChar {
            case "k", "K":
                multiplier = 1e3
                cleaned.removeLast()
            case "m", "M":
                multiplier = 1e6
                cleaned.removeLast()
            case "b", "B":
                multiplier = 1e9
                cleaned.removeLast()
            default:
                break
            }
        }
        guard !cleaned.isEmpty,
              cleaned != "-",
              cleaned != ".",
              cleaned != "-.",
              let parsed = Double(cleaned),
              parsed.isFinite else {
            return nil
        }
        let scaled = parsed * multiplier
        guard scaled.isFinite else { return nil }
        if let minimum, scaled < minimum - 1e-12 {
            return nil
        }
        if let maximum, scaled > maximum + 1e-12 {
            return nil
        }
        return scaled
    }

    /// Steps a numeric value up (`direction = 1`) or down (`direction = -1`), multiplying step by `10` when `tenSteps` (`Shift`) is true (`alertwin.js` `stepV`).
    public func stepNumber(_ current: Double, direction: Int, tenSteps: Bool = false) -> Double? {
        guard case .number(let ownStep, let decimals, let minimum, let maximum, _, _, let isCompactBig, _) = self,
              ownStep > 0,
              direction != 0 else {
            return nil
        }
        // Shares and dollars of a day differ a thousandfold from stock to stock: the step follows the number.
        let step = isCompactBig ? max(1.0, AlertKindCatalog.secondFigure(of: current)) : ownStep
        let dir = direction > 0 ? 1.0 : -1.0
        let delta = step * (tenSteps ? 10.0 : 1.0)
        let raw = ((current + dir * delta) / delta).rounded() * delta
        let scale = pow(10.0, Double(decimals + 2))
        var next = (raw * scale).rounded() / scale
        if let minimum {
            next = max(minimum, next)
        }
        if let maximum {
            next = min(maximum, next)
        }
        return next
    }

    /// Validation hint shown on an invalid inline number token (`alertwin.js`).
    public var validationHint: String {
        guard case .number(_, _, let minimum, let maximum, _, _, _, _) = self else {
            return ""
        }
        var text = "Type a number"
        if let minimum {
            text += " from \(formatNumber(minimum))"
        }
        if let maximum {
            text += " to \(formatNumber(maximum))"
        }
        return text
    }
}

/// Rendered inline token in the `New Alert` sentence well (`alertwin.js` `tokens`).
public enum AlertSentenceToken: Sendable, Hashable, Codable {
    case text(String)
    case numberField(
        key: AlertFieldKey,
        value: Double,
        formattedText: String,
        suffix: String,
        spec: AlertFieldSpec
    )
    case pickerField(
        key: AlertFieldKey,
        selectedId: String,
        selectedLabel: String,
        options: [AlertPickerOption]
    )
}

// MARK: - AlertKindSpec & Grid Cell Spec

/// Pure data specification for one condition kind in the catalog (`PLAN.md` T06, `ANSWERS.md` Q2, `ALERTS2.md`).
public struct AlertKindSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: AlertKindId
    public let group: AlertGroupId
    public let family: AlertConditionFamily
    public let baseTitle: String
    public let twinId: AlertKindId?
    public let tooltip: String?
    public let fields: [AlertFieldKey: AlertFieldSpec]
    public let supportsHistoricalPreview: Bool
    public let noPreviewReason: String?
    public let allowedOnAccountSubject: Bool
    public let ibStatus: AlertIBDataStatus
    /// Whether live streaming data is required (vs also firing on 15-min delayed quotes, `ALERTS.md` §5).
    public let requiresLiveData: Bool
    /// Fixed quiet-time override in minutes (`nil` uses the engine's `defaultQuietMinutes`, usually `5`; fastMove uses `windowMinutes`).
    public let fixedQuietMinutes: Int?

    public init(
        id: AlertKindId,
        group: AlertGroupId,
        family: AlertConditionFamily,
        baseTitle: String,
        twinId: AlertKindId? = nil,
        tooltip: String? = nil,
        fields: [AlertFieldKey: AlertFieldSpec] = [:],
        supportsHistoricalPreview: Bool,
        noPreviewReason: String? = nil,
        allowedOnAccountSubject: Bool = false,
        ibStatus: AlertIBDataStatus,
        requiresLiveData: Bool = true,
        fixedQuietMinutes: Int? = nil
    ) {
        self.id = id
        self.group = group
        self.family = family
        self.baseTitle = baseTitle
        self.twinId = twinId
        self.tooltip = tooltip
        self.fields = fields
        self.supportsHistoricalPreview = supportsHistoricalPreview
        self.noPreviewReason = noPreviewReason
        self.allowedOnAccountSubject = allowedOnAccountSubject
        self.ibStatus = ibStatus
        self.requiresLiveData = requiresLiveData
        self.fixedQuietMinutes = fixedQuietMinutes
    }

    /// Quiet window in minutes for `Every Time` repeats (`alertwin.js` `QUIET`, `qa-model.js` `QUIET`).
    public func quietMinutes(
        for parameters: AlertParameterValues,
        defaultQuietMinutes: Int = 5
    ) -> Int {
        if family == .fastMove {
            return max(1, parameters.int(for: .windowMinutes, default: 5) ?? 5)
        }
        if let fixedQuietMinutes {
            return max(0, fixedQuietMinutes)
        }
        return max(0, defaultQuietMinutes)
    }

    /// Reason why `Every Time` is dimmed for cumulative day volume/turnover (`ALERTS.md` §3.3).
    public var everyTimeDimmedReason: String? {
        family == .cumulativeVolume ? "Volume only grows during a trading day." : nil
    }
}

/// One cell in the `New Alert` grouped grid (`aw-one` single button or `aw-pair` joined twin buttons; `33` cells total across the catalog).
public struct AlertGridCellSpec: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let group: AlertGroupId
    public let primary: AlertKindSpec
    public let twin: AlertKindSpec?

    public init(primary: AlertKindSpec, twin: AlertKindSpec? = nil) {
        self.id = primary.id.rawValue
        self.group = primary.group
        self.primary = primary
        self.twin = twin
    }

    public var isTwinPair: Bool { twin != nil }

    public var items: [AlertKindSpec] {
        if let twin {
            return [primary, twin]
        }
        return [primary]
    }
}

/// Subject-filtered group of grid cells in the `New Alert` window (`alertwin.js` `grid`).
public struct AlertGridGroupSpec: Sendable, Hashable, Codable, Identifiable {
    public let group: AlertGroupId
    public let title: String
    public let cells: [AlertGridCellSpec]

    public var id: AlertGroupId { group }

    public init(group: AlertGroupId, title: String? = nil, cells: [AlertGridCellSpec]) {
        self.group = group
        self.title = title ?? group.title
        self.cells = cells
    }
}

// MARK: - AlertKindCatalog

/// Data-driven catalog of all 33 `ALERTS2.md` condition grid cells (`44` selectable `AlertKindId`s across 9 groups) with smart defaults, inline token parsing, and sentence generation (`alertwin.js`).
public struct AlertKindCatalog: Sendable, Hashable, Codable {
    /// Standard shared catalog loaded from the `ALERTS2.md` specification table.
    public static let shared = AlertKindCatalog()

    /// Ordered table of all selectable `AlertKindSpec` definitions (`44` buttons).
    public let specs: [AlertKindSpec]
    private let specsById: [AlertKindId: AlertKindSpec]

    /// Creates a catalog from an explicit data table (`ANSWERS.md` Q2: "the table of kinds is data").
    public init(specs: [AlertKindSpec] = AlertKindCatalog.defaultSpecs) {
        self.specs = specs
        var index: [AlertKindId: AlertKindSpec] = [:]
        for spec in specs {
            index[spec.id] = spec
        }
        self.specsById = index
    }

    /// Looks up the `AlertKindSpec` for `id`.
    public func spec(for id: AlertKindId) -> AlertKindSpec {
        specsById[id] ?? Self.fallbackSpec(for: id)
    }

    /// All 33 twin-joined grid cells across the entire catalog (`ALERTS2.md` §Sentences, `alertwin.js`).
    public var allCells: [AlertGridCellSpec] {
        buildCells(from: specs)
    }

    /// Visible `AlertGroupId`s in display order for `subject` (`ALERTS2.md` §As built, `alertwin.js` `groupsFor`).
    public func groups(for subject: AlertSubject) -> [AlertGroupId] {
        switch subject.category {
        case .account:
            return [.account, .events]
        case .stockPosition:
            return [.myPosition, .price, .today, .fastMove, .volume, .indicators, .events]
        case .option:
            return [.option, .price, .today, .fastMove, .volume, .indicators, .events]
        case .symbol:
            return [.price, .today, .fastMove, .volume, .indicators, .events]
        }
    }

    /// Visible `AlertKindSpec`s in display order for `subject` (`alertwin.js` `kindsFor`).
    public func specs(for subject: AlertSubject) -> [AlertKindSpec] {
        let allowedGroups = groups(for: subject)
        let isIndex = subject.contract?.kind == .index
        return allowedGroups.flatMap { grp in
            specs.filter { spec in
                guard spec.group == grp else { return false }
                if subject.category == .account && grp == .events {
                    return spec.allowedOnAccountSubject
                }
                return !isIndex || !spec.id.needsTrading
            }
        }
    }

    /// Grouped 33-kind grid structure filtered for `subject` (`alertwin.js` `build` -> `grid`).
    public func grid(for subject: AlertSubject) -> [AlertGridGroupSpec] {
        let visibleSpecs = specs(for: subject)
        let visibleIds = Set(visibleSpecs.map(\.id))
        return groups(for: subject).compactMap { grp in
            let groupItems = visibleSpecs.filter { $0.group == grp }
            let cells = buildCells(from: groupItems, allowedTwinIds: visibleIds)
            guard !cells.isEmpty else { return nil }
            let title = (subject.category == .account && grp == .events) ? "At a Time" : grp.title
            return AlertGridGroupSpec(group: grp, title: title, cells: cells)
        }
    }

    /// Default initial `AlertKindId` when opening `New Alert` for `subject` (`alertwin.js` `sel`).
    public func defaultKind(for subject: AlertSubject) -> AlertKindId {
        switch subject.category {
        case .symbol:
            return .risesAbove
        case .stockPosition:
            return .backToMyCost
        case .option:
            return .stockNearStrike
        case .account:
            return .accountDayPnLAbove
        }
    }

    /// Reason why a condition button is disabled/dimmed in the current context, or `nil` when active (`alertwin.js` `k.off`).
    public func disabledReason(for kind: AlertKindId, context: AlertSubjectContext) -> String? {
        switch kind {
        case .nearMyStop:
            if context.workingStopPrice == nil {
                let sym = context.subject.underlyingSymbol ?? "this symbol"
                return "No working stop order on \(sym)."
            }
            return nil
        case .newHeadline:
            if context.newsProviders.isEmpty {
                return "No news subscription in IB for headlines."
            }
            return nil
        case .stockCrossesBreakeven:
            return context.optionBreakevenPrice == nil ? "IBKR has sent no price of this option yet." : nil
        default:
            return nil
        }
    }

    // MARK: - Smart Defaults (ALERTS2.md §Defaults & alertwin.js)

    /// Computes the smart default parameters for `kind` given `context` (`ALERTS2.md` §Defaults, `alertwin.js` `def`).
    ///
    /// A number counted from a price, a volume or the account is left out while the broker has not sent it.
    public func defaultParameters(
        for kind: AlertKindId,
        context: AlertSubjectContext
    ) -> AlertParameterValues {
        let knownLast = context.quote?.last ?? context.quote?.referencePrice
        guard knownLast != nil || !Self.isCountedFromPrice(kind) else { return [:] }
        let last = knownLast ?? 0.0
        switch kind {
        case .risesAbove, .bidRisesAbove:
            return [.value: .number(Self.roundNearPrice(last * 1.03))]

        case .fallsBelow, .askFallsBelow:
            return [.value: .number(Self.roundNearPrice(last * 0.97))]

        case .entersRange:
            let minTick = context.subject.minTick
            let hi = (last * 0.98).rounded()
            let width = max(1.0, (last * 0.01).rounded())
            if hi - width >= minTick {
                return [.low: .number(hi - width), .high: .number(hi)]
            }
            let safeHi = max(minTick * 2.0, Self.snapToTick(last * 0.98, minTick: minTick))
            let safeWidth = max(minTick, Self.snapToTick(last * 0.01, minTick: minTick))
            let safeLo = max(minTick, Self.snapToTick(safeHi - safeWidth, minTick: minTick))
            return [.low: .number(safeLo), .high: .number(max(safeHi, Self.snapToTick(safeLo + minTick, minTick: minTick)))]

        case .upMoreThanPct, .downMoreThanPct:
            return [.value: .number(Self.computeUsualDailyMovePercent(dailyBars: context.dailyBars))]

        case .breaksTodayHigh, .breaksTodayLow, .crossesPreviousClose:
            return [:]

        case .fastRise, .fastFall:
            let fm = Self.computeFastMoveDefaultPercent(
                fiveMinuteBars: context.fiveMinuteBars,
                schedule: context.schedule
            )
            return [.value: .number(fm), .windowMinutes: .choice("5")]

        case .pullbackFromHigh, .bounceFromLow:
            return [.value: .number(2.0)]

        case .volumeAbove:
            guard let averageVolume = context.quote?.averageVolume else { return [:] }
            return Self.usualVolume(Double(averageVolume)).map { [.value: .number($0)] } ?? [:]

        case .usualFiveMinVolume:
            return [.value: .number(2.0)]

        case .turnoverAbove:
            guard let averageVolume = context.quote?.averageVolume else { return [:] }
            return Self.usualTurnover(Double(averageVolume) * last).map { [.value: .number($0)] } ?? [:]

        case .bidSizeAbove, .askSizeAbove:
            let largerSize = Double(max(context.quote?.bidSize ?? 0, context.quote?.askSize ?? 0))
            let computed = max(10_000.0, Self.roundUp(largerSize * 5.0, toMultipleOf: 10_000.0))
            return [.value: .number(computed)]

        case .movingAverage:
            let ma20 = Self.liveDailyMovingAverageThreshold(
                dailyBars: context.dailyBars,
                period: 20,
                exponential: false,
                forTradeDate: context.currentTradeDate
            )
            let dir = (ma20 != nil && last > (ma20 ?? last)) ? "down" : "up"
            return [.direction: .choice(dir), .period: .number(20)]

        case .exponentialMovingAverage:
            let ema20 = Self.liveDailyMovingAverageThreshold(
                dailyBars: context.dailyBars,
                period: 20,
                exponential: true,
                forTradeDate: context.currentTradeDate
            )
            let dir = (ema20 != nil && last > (ema20 ?? last)) ? "down" : "up"
            return [.direction: .choice(dir), .period: .number(20)]

        case .rsi:
            return [.direction: .choice("up"), .value: .number(70), .interval: .choice("1h")]

        case .macd:
            return [.direction: .choice("up"), .interval: .choice("1h")]

        case .bollinger:
            return [.direction: .choice("up"), .interval: .choice("1h")]

        case .kdj:
            return [.direction: .choice("up"), .interval: .choice("1h")]

        case .backToMyCost:
            return [:]

        case .positionPnLAbove:
            let rawQty = context.position?.quantity ?? 100
            let qty = Double(rawQty == 0 ? 100 : rawQty) * Double(max(1, context.position?.multiplier ?? 1))
            let avg = context.position?.averagePrice ?? last
            let pnl = (last - avg) * qty
            let posVal = abs(qty) * last
            return [.value: .number(Self.roundUp(pnl + posVal * 0.02, toMultipleOf: 1_000.0))]

        case .positionPnLBelow:
            let rawQty = context.position?.quantity ?? 100
            let qty = Double(rawQty == 0 ? 100 : rawQty) * Double(max(1, context.position?.multiplier ?? 1))
            let avg = context.position?.averagePrice ?? last
            let pnl = (last - avg) * qty
            let posVal = abs(qty) * last
            return [.value: .number(Self.roundDown(pnl - posVal * 0.02, toMultipleOf: 1_000.0))]

        case .nearMyStop:
            return [.value: .number(1.0)]

        case .losesMoreThanToday:
            let rawQty = context.position?.quantity ?? 100
            let qty = Double(rawQty == 0 ? 100 : rawQty) * Double(max(1, context.position?.multiplier ?? 1))
            let posVal = abs(qty) * last
            let rounded = max(1_000.0, (posVal * 0.025 / 1_000.0).rounded() * 1_000.0)
            return [.value: .number(rounded)]

        case .stockNearStrike:
            let strike = context.subject.contract?.option?.strike ?? last
            guard strike > 0 else { return [.value: .number(1.0)] }
            let distPct = abs(last / strike - 1.0) * 100.0
            let half = distPct.rounded() / 2.0
            return [.value: .number(max(0.5, half > 0 ? half : 0.5))]

        case .stockCrossesBreakeven:
            return [:]

        case .deltaBeyond:
            if let delta = context.optionQuote?.greeks?.delta ?? context.position?.greeks?.delta {
                let sign = delta < 0 ? -1.0 : 1.0
                let stepped = min(0.95, ((abs(delta) + 0.10) * 20.0).rounded() / 20.0)
                return [.value: .number(sign * stepped)]
            }
            return [.value: .number(0.50)]

        case .impliedVolAbove:
            if let iv = context.optionQuote?.greeks?.impliedVolatility
                ?? context.optionQuote?.optionImpliedVolatility
                ?? context.position?.greeks?.impliedVolatility {
                let ivPct = iv * 100.0
                return [.value: .number(Self.roundUp(ivPct + 2.5, toMultipleOf: 5.0))]
            }
            return [.value: .number(50)]

        case .impliedVolBelow:
            if let iv = context.optionQuote?.greeks?.impliedVolatility
                ?? context.optionQuote?.optionImpliedVolatility
                ?? context.position?.greeks?.impliedVolatility {
                let ivPct = iv * 100.0
                return [.value: .number(max(5.0, Self.roundDown(ivPct - 2.5, toMultipleOf: 5.0)))]
            }
            return [.value: .number(30)]

        case .daysBeforeExpiry:
            let dte = context.resolvedDaysToExpiry
            return [.value: .number(Double(min(7, max(1, dte - 1))))]

        case .optionPriceAbove:
            guard let base = context.position?.averagePrice
                ?? context.optionQuote?.midpoint
                ?? context.optionQuote?.markPrice else { return [:] }
            let minTick = context.subject.minTick
            return [.value: .number(max(minTick, Self.snapToTick(base * 2.0, minTick: minTick)))]

        case .optionPriceBelow:
            guard let base = context.position?.averagePrice
                ?? context.optionQuote?.midpoint
                ?? context.optionQuote?.markPrice else { return [:] }
            let minTick = context.subject.minTick
            return [.value: .number(max(minTick, Self.snapToTick(base / 2.0, minTick: minTick)))]

        case .accountDayPnLAbove:
            guard let account = context.account, !account.missing.contains(.dayPnL) else { return [:] }
            let dayPnL = account.dayPnL
            let netLiq = account.netLiquidation
            let target = max(1_000.0, ((dayPnL + netLiq * 0.02) / 5_000.0).rounded() * 5_000.0)
            return [.value: .number(target)]

        case .accountDayPnLBelow:
            guard let netLiq = context.account?.netLiquidation else { return [:] }
            let loss = (netLiq * 0.01 / 500.0).rounded() * 500.0
            return [.value: .number(-max(500.0, loss))]

        case .marginCushionBelow:
            guard let account = context.account, !account.missing.contains(.excessLiquidity) else { return [:] }
            let cushionPct = account.computedCushionPercent
            let target = max(5.0, ((cushionPct - 20.0) / 5.0).rounded() * 5.0)
            return [.value: .number(target)]

        case .haltedOrResumed, .newHeadline:
            return [:]

        case .reminderAtTime:
            return [.value: .choice(AlertReminderTiming.minutesBeforeClose15.rawValue)]
        }
    }

    /// Whether the suggested number of `kind` is a share of the last price of the stock.
    private static func isCountedFromPrice(_ kind: AlertKindId) -> Bool {
        switch kind {
        case .risesAbove, .fallsBelow, .bidRisesAbove, .askFallsBelow, .entersRange, .turnoverAbove,
             .positionPnLAbove, .positionPnLBelow, .losesMoreThanToday, .stockNearStrike:
            return true
        default:
            return false
        }
    }

    /// Resolves effective parameters by merging any user overrides onto `defaultParameters(for:context:)`.
    public func resolvedParameters(
        for kind: AlertKindId,
        overrides: AlertParameterValues = [:],
        context: AlertSubjectContext
    ) -> AlertParameterValues {
        defaultParameters(for: kind, context: context).merging(overrides)
    }

    /// The two ends of a range, the lower one first, also when they were typed the other way round.
    private static func inOrder(_ parameters: AlertParameterValues) -> AlertParameterValues {
        guard let low = parameters.number(for: .low), let high = parameters.number(for: .high), low > high else { return parameters }
        return parameters.merging([.low: .number(high), .high: .number(low)])
    }

    /// Builds a complete default `AlertCondition` for `kind` in `context`, capturing relevant reference levels.
    public func makeDefaultCondition(
        for kind: AlertKindId,
        overrides: AlertParameterValues = [:],
        context: AlertSubjectContext
    ) -> AlertCondition {
        let params = Self.inOrder(resolvedParameters(for: kind, overrides: overrides, context: context))
        let basis: AlertPriceBasis?
        switch kind {
        case .risesAbove, .fallsBelow:
            basis = .last
        case .bidRisesAbove:
            basis = .bid
        case .askFallsBelow:
            basis = .ask
        case .optionPriceAbove, .optionPriceBelow:
            basis = .midpoint
        default:
            basis = nil
        }

        let captured: Double?
        switch kind {
        case .breaksTodayHigh:
            captured = context.quote?.high
        case .breaksTodayLow:
            captured = context.quote?.low
        case .crossesPreviousClose, .upMoreThanPct, .downMoreThanPct, .losesMoreThanToday:
            captured = context.quote?.previousClose ?? context.position?.previousClose
        case .backToMyCost:
            captured = context.position?.averagePrice
        case .nearMyStop:
            captured = context.workingStopPrice
        case .stockNearStrike:
            captured = context.quote?.last ?? context.position?.greeks?.underlyingPrice
        case .stockCrossesBreakeven:
            captured = context.optionBreakevenPrice
        default:
            captured = nil
        }

        return AlertCondition(
            kind: kind,
            parameters: params,
            priceBasis: basis,
            capturedReferencePrice: captured
        )
    }

    // MARK: - Grid Button Labels, Inline Sentence Tokens, "now ..." Line & Summary Sentence

    /// Button label shown inside the `Alert me when` grid cell (`alertwin.js` `k.b`).
    public func buttonTitle(
        for kind: AlertKindId,
        parameters: AlertParameterValues? = nil,
        context: AlertSubjectContext
    ) -> String {
        let v = parameters ?? defaultParameters(for: kind, context: context)
        let dp = context.subject.priceDecimals
        switch kind {
        case .risesAbove:
            return "Rises Above \(KeelFormat.decimal(v.number(for: .value), decimals: dp))"
        case .fallsBelow:
            return "Falls Below \(KeelFormat.decimal(v.number(for: .value), decimals: dp))"
        case .upMoreThanPct:
            return "Up More Than \(Self.shortPercent(v.number(for: .value)))"
        case .downMoreThanPct:
            return "Down More Than \(Self.shortPercent(v.number(for: .value)))"
        case .breaksTodayHigh:
            return "Breaks Today\u{2019}s High \(KeelFormat.decimal(context.quote?.high, decimals: dp))"
        case .breaksTodayLow:
            return "Breaks Today\u{2019}s Low \(KeelFormat.decimal(context.quote?.low, decimals: dp))"
        case .crossesPreviousClose:
            return "Crosses Previous Close \(KeelFormat.decimal(context.quote?.previousClose, decimals: dp))"
        case .fastRise:
            let w = v.int(for: .windowMinutes, default: 5) ?? 5
            return "Rises \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% in \(w) min"
        case .fastFall:
            let w = v.int(for: .windowMinutes, default: 5) ?? 5
            return "Falls \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% in \(w) min"
        case .pullbackFromHigh:
            return "Pulls Back \(Self.shortPercent(v.number(for: .value))) From Its High"
        case .bounceFromLow:
            return "Bounces \(Self.shortPercent(v.number(for: .value))) From Its Low"
        case .backToMyCost:
            return "Back to My Cost \(KeelFormat.decimal(context.position?.averagePrice, decimals: dp))"
        case .nearMyStop:
            if let stop = context.workingStopPrice {
                return "Near My Stop \(KeelFormat.decimal(stop, decimals: dp))"
            }
            return "Near My Stop"
        case .losesMoreThanToday:
            let loss = v.number(for: .value).map { Self.formatUSD($0, signed: false) } ?? KeelFormat.emDash
            return "Loses More Than \(loss) Today"
        default:
            return spec(for: kind).baseTitle
        }
    }

    /// Builds the interactive inline sentence tokens (`text`, `numberField`, `pickerField`) for `kind` (`alertwin.js` `k.say` + `tokens`).
    public func sentenceTokens(
        for kind: AlertKindId,
        parameters: AlertParameterValues,
        context: AlertSubjectContext
    ) -> [AlertSentenceToken] {
        let s = spec(for: kind)
        let v = resolvedParameters(for: kind, overrides: parameters, context: context)
        let sym = context.subject.underlyingSymbol ?? ""
        let dp = context.subject.priceDecimals
        let optLabel = context.subject.contract?.displayLabel ?? sym

        func fieldToken(_ key: AlertFieldKey) -> AlertSentenceToken {
            guard let fieldSpec = s.fields[key] else {
                return .text("")
            }
            switch fieldSpec {
            case .number(_, _, _, _, let suffix, let isUSD, _, _):
                let num = v.number(for: key) ?? 0.0
                return .numberField(
                    key: key,
                    value: num,
                    formattedText: fieldSpec.formatNumber(num),
                    suffix: isUSD ? "" : suffix,
                    spec: fieldSpec
                )
            case .picker(let options):
                let rawChoice = v.choice(for: key) ?? options.first?.id ?? ""
                let chosen = options.first(where: { $0.id == rawChoice }) ?? options.first ?? AlertPickerOption(id: rawChoice, label: rawChoice)
                return .pickerField(
                    key: key,
                    selectedId: chosen.id,
                    selectedLabel: chosen.label,
                    options: options
                )
            }
        }

        switch kind {
        case .risesAbove:
            return [.text("\(sym) rises above "), fieldToken(.value)]
        case .fallsBelow:
            return [.text("\(sym) falls below "), fieldToken(.value)]
        case .bidRisesAbove:
            return [.text("\(sym) bid rises above "), fieldToken(.value)]
        case .askFallsBelow:
            return [.text("\(sym) ask falls below "), fieldToken(.value)]
        case .entersRange:
            return [.text("\(sym) enters "), fieldToken(.low), .text(" to "), fieldToken(.high)]
        case .upMoreThanPct:
            return [.text("\(sym) is up more than "), fieldToken(.value), .text(" today")]
        case .downMoreThanPct:
            return [.text("\(sym) is down more than "), fieldToken(.value), .text(" today")]
        case .breaksTodayHigh:
            return [.text("\(sym) breaks today\u{2019}s high \(KeelFormat.decimal(context.quote?.high, decimals: dp))")]
        case .breaksTodayLow:
            return [.text("\(sym) breaks today\u{2019}s low \(KeelFormat.decimal(context.quote?.low, decimals: dp))")]
        case .crossesPreviousClose:
            return [.text("\(sym) crosses the previous close \(KeelFormat.decimal(context.quote?.previousClose, decimals: dp))")]
        case .fastRise:
            return [.text("\(sym) rises "), fieldToken(.value), .text(" within "), fieldToken(.windowMinutes)]
        case .fastFall:
            return [.text("\(sym) falls "), fieldToken(.value), .text(" within "), fieldToken(.windowMinutes)]
        case .pullbackFromHigh:
            return [.text("\(sym) pulls back "), fieldToken(.value), .text(" from the day\u{2019}s high")]
        case .bounceFromLow:
            return [.text("\(sym) bounces "), fieldToken(.value), .text(" from the day\u{2019}s low")]
        case .volumeAbove:
            return [.text("\(sym)\u{2019}s volume today passes "), fieldToken(.value), .text(" shares")]
        case .usualFiveMinVolume:
            return [.text("\(sym) trades "), fieldToken(.value), .text(" its usual 5-minute volume for that time of day")]
        case .turnoverAbove:
            return [.text("\(sym)\u{2019}s turnover today passes "), fieldToken(.value)]
        case .bidSizeAbove:
            return [.text("\(sym) bid size passes "), fieldToken(.value), .text(" shares")]
        case .askSizeAbove:
            return [.text("\(sym) ask size passes "), fieldToken(.value), .text(" shares")]
        case .movingAverage:
            return [.text("\(sym) "), fieldToken(.direction), .text(" its "), fieldToken(.period), .text("-day average")]
        case .exponentialMovingAverage:
            return [.text("\(sym) "), fieldToken(.direction), .text(" its "), fieldToken(.period), .text("-day EMA")]
        case .rsi:
            return [.text("\(sym) RSI 14 on "), fieldToken(.interval), .text(" bars "), fieldToken(.direction), .text(" "), fieldToken(.value)]
        case .macd:
            return [.text("\(sym) MACD on "), fieldToken(.interval), .text(" bars makes a "), fieldToken(.direction)]
        case .bollinger:
            return [.text("\(sym) touches the "), fieldToken(.direction), .text(" Bollinger band (20, 2) on "), fieldToken(.interval), .text(" bars")]
        case .kdj:
            return [.text("\(sym) KDJ on "), fieldToken(.interval), .text(" bars: K "), fieldToken(.direction), .text(" D")]
        case .backToMyCost:
            let avg = context.position?.averagePrice ?? 0.0
            let last = context.quote?.last ?? avg
            let verb = last >= avg ? "falls back to my cost" : "rises back to my cost"
            return [.text("\(sym) \(verb) \(KeelFormat.decimal(avg, decimals: dp))")]
        case .positionPnLAbove:
            return [.text("My \(sym) P&L rises above "), fieldToken(.value)]
        case .positionPnLBelow:
            return [.text("My \(sym) P&L falls below "), fieldToken(.value)]
        case .nearMyStop:
            let stopText = context.workingStopPrice.map { KeelFormat.decimal($0, decimals: dp) } ?? ""
            return [.text("\(sym) comes within "), fieldToken(.value), .text(" of my stop \(stopText)")]
        case .losesMoreThanToday:
            return [.text("My \(sym) position loses more than "), fieldToken(.value), .text(" today")]
        case .stockNearStrike:
            let strikeText = context.subject.contract?.option?.strikeLabel ?? KeelFormat.decimal(context.subject.contract?.option?.strike, decimals: 0)
            return [.text("\(sym) comes within "), fieldToken(.value), .text(" of the \(strikeText) strike")]
        case .stockCrossesBreakeven:
            return [.text("\(sym) crosses the breakeven \(KeelFormat.decimal(context.optionBreakevenPrice, decimals: dp))")]
        case .deltaBeyond:
            return [.text("Delta of \(optLabel) goes beyond "), fieldToken(.value)]
        case .impliedVolAbove:
            return [.text("Implied volatility of \(optLabel) rises above "), fieldToken(.value)]
        case .impliedVolBelow:
            return [.text("Implied volatility of \(optLabel) falls below "), fieldToken(.value)]
        case .daysBeforeExpiry:
            return [.text("\(optLabel) is "), fieldToken(.value), .text(" before it expires")]
        case .optionPriceAbove:
            return [.text("\(optLabel) midpoint rises above "), fieldToken(.value)]
        case .optionPriceBelow:
            return [.text("\(optLabel) midpoint falls below "), fieldToken(.value)]
        case .accountDayPnLAbove:
            return [.text("My account\u{2019}s P&L today rises above "), fieldToken(.value)]
        case .accountDayPnLBelow:
            return [.text("My account\u{2019}s P&L today falls below "), fieldToken(.value)]
        case .marginCushionBelow:
            return [.text("My margin cushion falls below "), fieldToken(.value)]
        case .haltedOrResumed:
            return [.text("\(sym) is halted or resumes trading")]
        case .newHeadline:
            return [.text("A new headline mentions \(sym)")]
        case .reminderAtTime:
            let prefix = context.subject.underlyingSymbol.map { "Remind me about \($0) " } ?? "Remind me "
            return [.text(prefix), fieldToken(.value)]
        }
    }

    /// Plain-text summary sentence stored on `AlertRule` (`alertwin.js` `k.text`).
    public func summaryText(
        for kind: AlertKindId,
        parameters: AlertParameterValues,
        context: AlertSubjectContext
    ) -> String {
        let v = Self.inOrder(resolvedParameters(for: kind, overrides: parameters, context: context))
        let sym = context.subject.underlyingSymbol ?? ""
        let dp = context.subject.priceDecimals
        let optLabel = context.subject.contract?.displayLabel ?? sym
        let ivShort = (v.choice(for: .interval) == "5m") ? "5 min" : "1 hour"

        switch kind {
        case .risesAbove:
            return "\(sym) rises above \(KeelFormat.decimal(v.number(for: .value), decimals: dp))"
        case .fallsBelow:
            return "\(sym) falls below \(KeelFormat.decimal(v.number(for: .value), decimals: dp))"
        case .bidRisesAbove:
            return "\(sym) bid rises above \(KeelFormat.decimal(v.number(for: .value), decimals: dp))"
        case .askFallsBelow:
            return "\(sym) ask falls below \(KeelFormat.decimal(v.number(for: .value), decimals: dp))"
        case .entersRange:
            return "\(sym) enters \(KeelFormat.decimal(v.number(for: .low), decimals: dp)) to \(KeelFormat.decimal(v.number(for: .high), decimals: dp))"
        case .upMoreThanPct:
            return "\(sym) is up more than \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% today"
        case .downMoreThanPct:
            return "\(sym) is down more than \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% today"
        case .breaksTodayHigh:
            return "\(sym) breaks today\u{2019}s high \(KeelFormat.decimal(context.quote?.high, decimals: dp))"
        case .breaksTodayLow:
            return "\(sym) breaks today\u{2019}s low \(KeelFormat.decimal(context.quote?.low, decimals: dp))"
        case .crossesPreviousClose:
            return "\(sym) crosses the previous close \(KeelFormat.decimal(context.quote?.previousClose, decimals: dp))"
        case .fastRise:
            let w = v.int(for: .windowMinutes, default: 5) ?? 5
            return "\(sym) rises \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% within \(w) minutes"
        case .fastFall:
            let w = v.int(for: .windowMinutes, default: 5) ?? 5
            return "\(sym) falls \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% within \(w) minutes"
        case .pullbackFromHigh:
            return "\(sym) pulls back \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% from the day\u{2019}s high"
        case .bounceFromLow:
            return "\(sym) bounces \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% from the day\u{2019}s low"
        case .volumeAbove:
            return "\(sym)\u{2019}s volume today passes \(Self.formatBigMagnitude(v.number(for: .value) ?? 0)) shares"
        case .usualFiveMinVolume:
            return "\(sym) trades \(KeelFormat.decimal(v.number(for: .value), decimals: 1))\u{00D7} its usual 5-minute volume"
        case .turnoverAbove:
            return "\(sym)\u{2019}s turnover today passes $\(Self.formatBigMagnitude(v.number(for: .value) ?? 0))"
        case .bidSizeAbove:
            return "\(sym) bid size passes \(KeelFormat.decimal(v.number(for: .value), decimals: 0)) shares"
        case .askSizeAbove:
            return "\(sym) ask size passes \(KeelFormat.decimal(v.number(for: .value), decimals: 0)) shares"
        case .movingAverage:
            let verb = (v.choice(for: .direction) == "up") ? "crosses above" : "crosses below"
            let n = v.int(for: .period, default: 20) ?? 20
            return "\(sym) \(verb) its \(n)-day average"
        case .exponentialMovingAverage:
            let verb = (v.choice(for: .direction) == "up") ? "crosses above" : "crosses below"
            let n = v.int(for: .period, default: 20) ?? 20
            return "\(sym) \(verb) its \(n)-day EMA"
        case .rsi:
            let verb = (v.choice(for: .direction) == "up") ? "rises above" : "falls below"
            let lvl = v.int(for: .value, default: 70) ?? 70
            return "\(sym) RSI 14 (\(ivShort)) \(verb) \(lvl)"
        case .macd:
            let cross = (v.choice(for: .direction) == "up") ? "golden cross" : "death cross"
            return "\(sym) MACD (\(ivShort)) \(cross)"
        case .bollinger:
            let side = (v.choice(for: .direction) == "up") ? "upper" : "lower"
            return "\(sym) touches the \(side) Bollinger band (\(ivShort))"
        case .kdj:
            let side = (v.choice(for: .direction) == "up") ? "above" : "below"
            return "\(sym) KDJ (\(ivShort)): K crosses \(side) D"
        case .backToMyCost:
            return "\(sym) back to my cost \(KeelFormat.decimal(context.position?.averagePrice, decimals: dp))"
        case .positionPnLAbove:
            return "My \(sym) P&L rises above \(Self.formatUSD(v.number(for: .value) ?? 0, signed: true))"
        case .positionPnLBelow:
            return "My \(sym) P&L falls below \(Self.formatUSD(v.number(for: .value) ?? 0, signed: true))"
        case .nearMyStop:
            return "\(sym) within \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% of my stop \(KeelFormat.decimal(context.workingStopPrice, decimals: dp))"
        case .losesMoreThanToday:
            return "My \(sym) position loses more than \(Self.formatUSD(v.number(for: .value) ?? 0, signed: false)) today"
        case .stockNearStrike:
            let strikeText = context.subject.contract?.option?.strikeLabel ?? KeelFormat.decimal(context.subject.contract?.option?.strike, decimals: 0)
            return "\(sym) within \(KeelFormat.decimal(v.number(for: .value), decimals: 1))% of the \(strikeText) strike"
        case .stockCrossesBreakeven:
            return "\(sym) crosses the breakeven \(KeelFormat.decimal(context.optionBreakevenPrice, decimals: dp))"
        case .deltaBeyond:
            let num = v.number(for: .value) ?? 0
            let sign = num < 0 ? KeelFormat.minusSign : ""
            return "\(optLabel) delta beyond \(sign)\(KeelFormat.decimal(abs(num), decimals: 2))"
        case .impliedVolAbove:
            return "\(optLabel) IV above \(KeelFormat.decimal(v.number(for: .value), decimals: 0))%"
        case .impliedVolBelow:
            return "\(optLabel) IV below \(KeelFormat.decimal(v.number(for: .value), decimals: 0))%"
        case .daysBeforeExpiry:
            let days = v.int(for: .value, default: 7) ?? 7
            return "\(optLabel): \(days) \(days == 1 ? "day" : "days") before it expires"
        case .optionPriceAbove:
            return "\(optLabel) midpoint rises above \(KeelFormat.decimal(v.number(for: .value), decimals: 2))"
        case .optionPriceBelow:
            return "\(optLabel) midpoint falls below \(KeelFormat.decimal(v.number(for: .value), decimals: 2))"
        case .accountDayPnLAbove:
            return "Account P&L today above \(Self.formatUSD(v.number(for: .value) ?? 0, signed: true))"
        case .accountDayPnLBelow:
            return "Account P&L today below \(Self.formatUSD(v.number(for: .value) ?? 0, signed: true))"
        case .marginCushionBelow:
            return "Margin cushion below \(KeelFormat.decimal(v.number(for: .value), decimals: 0))%"
        case .haltedOrResumed:
            return "\(sym) is halted or resumes"
        case .newHeadline:
            return "New headline on \(sym)"
        case .reminderAtTime:
            let timing = AlertReminderTiming(rawValue: v.choice(for: .value) ?? "") ?? .minutesBeforeClose15
            // Two of them in the list have to be told apart.
            return sym.isEmpty ? "Reminder \(timing.shortPhrase)" : "\(sym): reminder \(timing.shortPhrase)"
        }
    }

    /// Muted `"now ..."` live-context line displayed beneath the sentence well (`alertwin.js` `k.now`).
    public func nowText(
        for kind: AlertKindId,
        parameters: AlertParameterValues,
        context: AlertSubjectContext
    ) -> String {
        let v = resolvedParameters(for: kind, overrides: parameters, context: context)
        let dp = context.subject.priceDecimals
        let last = context.quote?.last

        func nearText(_ level: Double?) -> String {
            guard let level, let last, last > 0 else { return "" }
            let pct = abs((level / last - 1.0) * 100.0)
            return "now \(KeelFormat.decimal(last, decimals: dp)), \(KeelFormat.decimal(pct, decimals: 1))% away"
        }

        // "Comes within 1.0% of" a price: how far it is from that price itself, not from the edge of the band around it.
        func bandText(around price: Double) -> String {
            guard let last, last > 0, price > 0 else { return "" }
            let pct = abs(last / price - 1.0) * 100.0
            return "now \(KeelFormat.decimal(last, decimals: dp)), \(KeelFormat.decimal(pct, decimals: 1))% away"
        }

        switch kind {
        case .risesAbove, .fallsBelow:
            return nearText(v.number(for: .value))
        case .bidRisesAbove:
            guard let bid = context.quote?.bid else { return "" }
            return "bid now \(KeelFormat.decimal(bid, decimals: dp))"
        case .askFallsBelow:
            guard let ask = context.quote?.ask else { return "" }
            return "ask now \(KeelFormat.decimal(ask, decimals: dp))"
        case .entersRange:
            guard let last else { return "" }
            let lo = min(v.number(for: .low) ?? last, v.number(for: .high) ?? last)
            let hi = max(v.number(for: .low) ?? last, v.number(for: .high) ?? last)
            if last > hi { return nearText(hi) }
            if last < lo { return nearText(lo) }
            return "now \(KeelFormat.decimal(last, decimals: dp)), inside"
        case .upMoreThanPct, .downMoreThanPct:
            guard let chgPct = context.quote?.changePercent else { return "" }
            return "now \(KeelFormat.percent(chgPct, decimals: 2, signed: true))"
        case .breaksTodayHigh:
            return nearText(context.quote?.high)
        case .breaksTodayLow:
            return nearText(context.quote?.low)
        case .crossesPreviousClose:
            return nearText(context.quote?.previousClose)
        case .fastRise, .fastFall:
            return ""
        case .pullbackFromHigh:
            guard let last, let high = context.quote?.high, high > 0 else { return "" }
            return "now \(KeelFormat.decimal((1.0 - last / high) * 100.0, decimals: 1))% below the high"
        case .bounceFromLow:
            guard let last, let low = context.quote?.low, low > 0 else { return "" }
            return "now \(KeelFormat.decimal((last / low - 1.0) * 100.0, decimals: 1))% above the low"
        case .volumeAbove:
            guard let vol = context.quote?.volume else { return "" }
            guard let avg = context.quote?.averageVolume.map(Double.init), avg > 0 else {
                return "now \(Self.formatBigReading(Double(vol)))"
            }
            return "now \(Self.formatBigReading(Double(vol))), usual \(Self.formatBigReading(avg))"
        case .usualFiveMinVolume:
            return "usual: the same 5 minutes on the 9 days before"
        case .turnoverAbove:
            guard let vol = context.quote?.volume,
                  let px = context.quote?.vwap ?? context.quote?.last else { return "" }
            return "now $\(Self.formatBigReading(Double(vol) * px))"
        case .bidSizeAbove:
            guard let sz = context.quote?.bidSize else { return "" }
            return "now \(KeelFormat.integer(sz))"
        case .askSizeAbove:
            guard let sz = context.quote?.askSize else { return "" }
            return "now \(KeelFormat.integer(sz))"
        case .movingAverage:
            let n = v.int(for: .period, default: 20) ?? 20
            guard let lvl = Self.liveDailyMovingAverageThreshold(
                dailyBars: context.dailyBars,
                period: n,
                exponential: false,
                forTradeDate: context.currentTradeDate
            ),
                  let last else { return "" }
            return "average now \(KeelFormat.decimal(lvl, decimals: dp)), price \(KeelFormat.decimal(last, decimals: dp))"
        case .exponentialMovingAverage:
            let n = v.int(for: .period, default: 20) ?? 20
            guard let lvl = Self.liveDailyMovingAverageThreshold(
                dailyBars: context.dailyBars,
                period: n,
                exponential: true,
                forTradeDate: context.currentTradeDate
            ),
                  let last else { return "" }
            return "EMA now \(KeelFormat.decimal(lvl, decimals: dp)), price \(KeelFormat.decimal(last, decimals: dp))"
        case .rsi:
            let bars = Self.indicatorBarsForNowText(intervalChoice: v.choice(for: .interval), context: context)
            guard !bars.isEmpty,
                  let lastRSI = Indicators.rsi(bars, period: 14).compactMap({ $0 }).last else {
                return "RSI 14"
            }
            return "RSI now \(KeelFormat.decimal(lastRSI, decimals: 0))"
        case .macd:
            return "MACD 12, 26, 9"
        case .bollinger:
            let bars = Self.indicatorBarsForNowText(intervalChoice: v.choice(for: .interval), context: context)
            if let lastBB = Indicators.bollinger(bars, period: 20, width: 2.0, useSampleStdDev: false).compactMap({ $0 }).last {
                return "band now \(KeelFormat.decimal(lastBB.lower, decimals: dp)) \u{2013} \(KeelFormat.decimal(lastBB.upper, decimals: dp))"
            }
            return "Bollinger 20, 2"
        case .kdj:
            return "KDJ 9, 3, 3"
        case .backToMyCost:
            return nearText(context.position?.averagePrice)
        case .positionPnLAbove, .positionPnLBelow:
            guard let pos = context.position, pos.quantity != 0, let last else { return "" }
            let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
            let pnl = (last - pos.averagePrice) * scale
            let target = v.number(for: .value) ?? 0.0
            let atPx = pos.averagePrice + target / scale
            return "now \(Self.formatUSD(pnl, signed: true)), sounds at \(KeelFormat.decimal(atPx, decimals: dp))"
        case .nearMyStop:
            return context.workingStopPrice.map(bandText) ?? ""
        case .losesMoreThanToday:
            guard let pos = context.position,
                  pos.quantity != 0,
                  let last,
                  let prev = context.quote?.previousClose else { return "" }
            let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
            let todayPnL = (last - prev) * scale
            let loss = v.number(for: .value) ?? 1_000.0
            let atPx = prev - loss / scale
            return "today \(Self.formatUSD(todayPnL, signed: true)), sounds at \(KeelFormat.decimal(atPx, decimals: dp))"
        case .stockNearStrike:
            return (context.subject.contract?.option?.strike).map(bandText) ?? ""
        case .stockCrossesBreakeven:
            return nearText(context.optionBreakevenPrice)
        case .deltaBeyond:
            guard let delta = context.optionQuote?.greeks?.delta ?? context.position?.greeks?.delta else { return "" }
            return "now \(KeelFormat.decimal(delta, decimals: 2))"
        case .impliedVolAbove, .impliedVolBelow:
            guard let iv = context.optionQuote?.greeks?.impliedVolatility
                ?? context.optionQuote?.optionImpliedVolatility
                ?? context.position?.greeks?.impliedVolatility else { return "" }
            let ivPct = iv * 100.0
            return "now \(KeelFormat.decimal(ivPct, decimals: 1))%"
        case .daysBeforeExpiry:
            let dte = context.resolvedDaysToExpiry
            let exp = context.optionExpiryLabel ?? ""
            let inDays = dte == 1 ? "in 1 day" : "in \(dte) days"
            return exp.isEmpty ? inDays : "expires \(exp), \(inDays)"
        case .optionPriceAbove, .optionPriceBelow:
            guard let mid = context.optionQuote?.midpoint ?? context.optionQuote?.markPrice else { return "" }
            return "midpoint now \(KeelFormat.decimal(mid, decimals: 2))"
        case .accountDayPnLAbove, .accountDayPnLBelow:
            guard let acct = context.account, !acct.missing.contains(.dayPnL) else { return "" }
            return "now \(Self.formatUSD(acct.dayPnL, signed: true))"
        case .marginCushionBelow:
            guard let acct = context.account, !acct.missing.contains(.excessLiquidity) else { return "" }
            return "now \(KeelFormat.decimal(acct.computedCushionPercent, decimals: 0))%"
        case .haltedOrResumed:
            return (context.quote?.isHalted == true) ? "halted now" : "trading now"
        case .newHeadline:
            let providers = context.newsProviders.prefix(3).joined(separator: ", ")
            return "from \(providers.isEmpty ? "your IB news subscriptions" : providers)"
        case .reminderAtTime:
            return "the close follows the day\u{2019}s hours (1:00 PM on a half day)"
        }
    }

    /// Horizontal chart price level drawn and tagged for `kind`, or `nil` if non-price (`alertwin.js` `k.px`).
    public func chartLevelPrice(
        for kind: AlertKindId,
        parameters: AlertParameterValues,
        context: AlertSubjectContext
    ) -> Double? {
        let v = resolvedParameters(for: kind, overrides: parameters, context: context)
        let minTick = context.subject.minTick
        switch kind {
        case .risesAbove, .fallsBelow:
            return v.number(for: .value)
        case .upMoreThanPct:
            guard let prev = context.quote?.previousClose, let pct = v.number(for: .value) else { return nil }
            return Self.snapToTick(prev * (1.0 + pct / 100.0), minTick: minTick)
        case .downMoreThanPct:
            guard let prev = context.quote?.previousClose, let pct = v.number(for: .value) else { return nil }
            return Self.snapToTick(prev * (1.0 - pct / 100.0), minTick: minTick)
        case .breaksTodayHigh:
            return context.quote?.high
        case .breaksTodayLow:
            return context.quote?.low
        case .crossesPreviousClose:
            return context.quote?.previousClose
        case .backToMyCost:
            return context.position?.averagePrice
        case .positionPnLAbove, .positionPnLBelow:
            guard let pos = context.position, pos.quantity != 0, let target = v.number(for: .value) else { return nil }
            let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
            return Self.snapToTick(pos.averagePrice + target / scale, minTick: minTick)
        case .nearMyStop:
            guard let stop = context.workingStopPrice, let pct = v.number(for: .value) else { return nil }
            let isShort = (context.position?.quantity ?? 1) < 0
            let raw = isShort ? stop * (1.0 - pct / 100.0) : stop * (1.0 + pct / 100.0)
            return Self.snapToTick(raw, minTick: minTick)
        case .losesMoreThanToday:
            guard let pos = context.position, pos.quantity != 0,
                  let prev = context.quote?.previousClose,
                  let loss = v.number(for: .value) else { return nil }
            let scale = Double(pos.quantity) * Double(max(1, pos.multiplier))
            return Self.snapToTick(prev - loss / scale, minTick: minTick)
        case .stockNearStrike:
            guard let strike = context.subject.contract?.option?.strike,
                  let pct = v.number(for: .value) else { return nil }
            let last = context.quote?.last ?? strike
            let sign = last >= strike ? 1.0 : -1.0
            return Self.snapToTick(strike * (1.0 + sign * pct / 100.0), minTick: minTick)
        case .stockCrossesBreakeven:
            return context.optionBreakevenPrice
        default:
            return nil
        }
    }

    /// Shaded price zone `(low, high)` drawn on the preview chart for `Enters a Range`, or `nil` (`alertwin.js` `k.zone`).
    public func chartRangeZone(
        for kind: AlertKindId,
        parameters: AlertParameterValues,
        context: AlertSubjectContext
    ) -> (low: Double, high: Double)? {
        guard kind == .entersRange else { return nil }
        let v = resolvedParameters(for: kind, overrides: parameters, context: context)
        guard let a = v.number(for: .low), let b = v.number(for: .high) else { return nil }
        return (min(a, b), max(a, b))
    }

    // MARK: - Math & Formatting Helpers (ALERTS2.md & alertwin.js)

    /// Snaps `price` to the nearest multiple of `minTick` (`0.01`, `0.05`, `0.0001`, etc.) without binary floating-point drift.
    public static func snapToTick(_ price: Double, minTick: Double = 0.01) -> Double {
        guard price.isFinite else { return 0.0 }
        let tick = (minTick.isFinite && minTick > 0) ? minTick : 0.01
        let snapped = (price / tick).rounded() * tick
        return (snapped * 100_000_000.0).rounded() / 100_000_000.0
    }

    /// Rounds a price to the nearest `$5` above `$100`, `$1` from `$20`, or `$0.10` below (`ALERTS2.md` §Defaults, `alertwin.js` `roundNear`).
    public static func roundNearPrice(_ price: Double) -> Double {
        guard price.isFinite, price > 0 else { return 1.0 }
        let step: Double = price >= 100.0 ? 5.0 : (price >= 20.0 ? 1.0 : 0.1)
        return (((price / step).rounded() * step) * 100.0).rounded() / 100.0
    }

    /// Quick-popover 3% step (`1.00` >= `$50`, `0.50` `$10..<$50`, `0.05` < `$10`, or `minTick` if larger), advancing one step if an existing alert already sits at that level (`ALERTS.md` §2.2 & §3.6, `qa-model.js`).
    public static func quickPopoverDefaultPrice(
        from basePrice: Double,
        existingLevelsOnSameSide: [Double] = [],
        minTick: Double = 0.01
    ) -> Double {
        guard basePrice.isFinite, basePrice > 0 else { return 1.0 }
        let rawStep: Double = basePrice >= 50.0 ? 1.0 : (basePrice >= 10.0 ? 0.5 : 0.05)
        let tick = (minTick.isFinite && minTick > 0) ? minTick : 0.01
        let step = max(rawStep, tick)
        var candidate = Self.snapToTick(((basePrice * 1.03) / step).rounded() * step, minTick: tick)
        while existingLevelsOnSameSide.contains(where: { abs($0 - candidate) < 1e-6 }) {
            candidate = Self.snapToTick(candidate + step, minTick: tick)
        }
        return candidate
    }

    /// `0.05%` price re-arm band rounded up to at least 1 tick (`ALERTS.md` §3.3, `alertwin.js` `band`, `qa-model.js` `band`).
    public static func priceRearmBand(forLevel level: Double, minTick: Double = 0.01) -> Double {
        let tick = (minTick.isFinite && minTick > 0) ? minTick : 0.01
        let raw = abs(level) * 0.0005
        let ceiledTicks = ceil(raw / tick - 1e-9)
        let scaled = (ceiledTicks * tick * 10_000.0).rounded() / 10_000.0
        return max(scaled, tick)
    }

    /// What the second figure of a number counts: 10 million of 182,400,000, and 10,000 of 800,000.
    static func secondFigure(of value: Double) -> Double {
        let mag = abs(value)
        guard mag.isFinite, mag >= 1 else { return 1 }
        // A little more than the number: the logarithm of 1,000 is not quite 3.
        return pow(10, floor(log10(mag * (1 + 1e-12))) - 1)
    }

    /// The volume that an alert starts with. The stocks of `ALERTS2.md` trade tens of millions of shares and get whole 10 millions; a
    /// smaller average keeps two figures of its own, rounded up.
    static func usualVolume(_ average: Double) -> Double? {
        guard average.isFinite, average > 0 else { return nil }
        if average >= 1e7 { return (average / 1e7).rounded() * 1e7 }
        return max(1, roundUp(average, toMultipleOf: max(1, secondFigure(of: average))))
    }

    /// In whole 5 billion dollars, or in two figures of its own below that.
    static func usualTurnover(_ average: Double) -> Double? {
        guard average.isFinite, average > 0 else { return nil }
        if average >= 5e9 { return roundUp(average, toMultipleOf: 5e9) }
        return max(1, roundUp(average, toMultipleOf: max(1, secondFigure(of: average))))
    }

    /// A big number that is watched, as short as it can be without another number coming out: `180M`, `1.5M`, `35.5B`, `20,000`.
    public static func formatBigMagnitude(_ value: Double) -> String {
        let mag = abs(value).rounded()
        for (unit, letter) in [(1e9, "B"), (1e6, "M")] where mag >= unit {
            for decimals in 0...3 {
                let parts = mag / unit * pow(10, Double(decimals))
                if abs(parts - parts.rounded()) < 1e-9 * max(1, parts) { return KeelFormat.decimal(mag / unit, decimals: decimals) + letter }
            }
            break
        }
        return KeelFormat.decimal(mag, decimals: 0)
    }

    /// A big number that is only read, such as the volume of the moment: `181M`, `1.2M`, `33.6B`.
    public static func formatBigReading(_ value: Double) -> String {
        let mag = abs(value)
        if mag >= 1e9 {
            let billions = mag / 1e9
            let hasFraction = abs(billions - billions.rounded()) > 1e-6
            return KeelFormat.decimal(billions, decimals: hasFraction ? 1 : 0) + "B"
        }
        if mag >= 1e6 { return KeelFormat.decimal(mag / 1e6, decimals: mag < 9.95e6 ? 1 : 0) + "M" }
        return KeelFormat.decimal(mag, decimals: 0)
    }

    /// `5%` for a whole number and `5.5%` otherwise: a button never says another number than the sentence.
    static func shortPercent(_ value: Double?) -> String {
        let tenths = value.map { ($0 * 10).rounded() }
        return KeelFormat.decimal(value, decimals: tenths.map { $0.truncatingRemainder(dividingBy: 10) == 0 } ?? true ? 0 : 1) + "%"
    }

    /// Formats whole-dollar USD with `U+2212` minus before `$` (`"−$2,500"`, `"+$8,000"`, `"$3,000"`) matching `alertwin.js` `usd`.
    public static func formatUSD(_ value: Double, signed: Bool) -> String {
        let rounded = value.rounded()
        if abs(rounded) < 0.5 {
            return "$0"
        }
        let sign: String
        if rounded < 0 {
            sign = KeelFormat.minusSign
        } else if signed {
            sign = "+"
        } else {
            sign = ""
        }
        return sign + "$" + KeelFormat.decimal(abs(rounded), decimals: 0)
    }

    /// Live `N`-day daily moving-average crossing threshold (`mean of prior N - 1 daily closes` for `MA(N)` so live price `p == (sum + p) / N`, or yesterday's `Indicators.ema(dailyCloses, period: N)` for `EMA(N)`, `ALERTS2.md` §Defaults & `alertwin.js` `dayLevel`).
    public static func liveDailyMovingAverageThreshold(
        dailyBars: [Bar],
        period: Int,
        exponential: Bool,
        forTradeDate: TradeDate? = nil
    ) -> Double? {
        let n = max(2, period)
        let sortedDaily = dailyBars.sorted { $0.timestamp < $1.timestamp }
        let closes = sortedDaily.map(\.close)
        let priorEndIndex: Int
        if let forTradeDate {
            // Locate the first bar on or after `forTradeDate`; if all daily bars precede `forTradeDate` (e.g. Pre-market/Overnight before today's daily bar exists), all bars in `sortedDaily` are prior closes.
            if let matchIdx = sortedDaily.firstIndex(where: { TradeDate(easternCalendarDateOf: $0.timestamp) >= forTradeDate }) {
                priorEndIndex = matchIdx
            } else {
                priorEndIndex = closes.count
            }
        } else {
            priorEndIndex = closes.count - 1
        }

        if exponential {
            guard closes.count >= n, priorEndIndex >= n else { return nil }
            let emaSeries = Indicators.ema(closes, period: n)
            return emaSeries[priorEndIndex - 1]
        } else {
            let priorCount = n - 1
            guard priorEndIndex >= priorCount else { return nil }
            let start = priorEndIndex - priorCount
            var sum = 0.0
            for idx in start..<priorEndIndex {
                sum += closes[idx]
            }
            return sum / Double(priorCount)
        }
    }

    private static func indicatorBarsForNowText(
        intervalChoice: String?,
        context: AlertSubjectContext
    ) -> [Bar] {
        let raw = context.fiveMinuteBars
        guard !raw.isEmpty else { return [] }
        if intervalChoice == "5m" {
            let ds = AlertPreviewDataset(
                symbol: context.subject.underlyingSymbol ?? "",
                hours: .preMarketToAfterHours,
                fiveMinuteBars: raw,
                currentTradeDate: context.currentTradeDate,
                schedule: context.schedule
            )
            let filtered = ds.fiveMinuteBars.map(\.bar)
            return filtered.isEmpty ? raw : filtered
        }
        if raw.allSatisfy({ $0.interval == .hour1 }) {
            return raw.sorted { $0.timestamp < $1.timestamp }
        }
        let ds = AlertPreviewDataset(
            symbol: context.subject.underlyingSymbol ?? "",
            hours: .preMarketToAfterHours,
            fiveMinuteBars: raw,
            currentTradeDate: context.currentTradeDate,
            schedule: context.schedule
        )
        let hours = ds.oneHourBars.map(\.bar)
        return hours.isEmpty ? raw : hours
    }

    internal static func roundCents(_ value: Double) -> Double {
        (value * 100.0).rounded() / 100.0
    }

    internal static func roundUp(_ value: Double, toMultipleOf step: Double) -> Double {
        guard step > 0 else { return value }
        return ceil(value / step - 1e-9) * step
    }

    internal static func roundDown(_ value: Double, toMultipleOf step: Double) -> Double {
        guard step > 0 else { return value }
        return floor(value / step + 1e-9) * step
    }

    internal static func computeUsualDailyMovePercent(dailyBars: [Bar]) -> Double {
        let tail = Array(dailyBars.suffix(21))
        guard tail.count >= 2 else { return 5.0 }
        var sumPct = 0.0
        var count = 0
        for i in 1..<tail.count {
            let prev = tail[i - 1].close
            guard prev > 0 else { continue }
            sumPct += abs(tail[i].close / prev - 1.0) * 100.0
            count += 1
        }
        guard count > 0 else { return 5.0 }
        let avgMove = sumPct / Double(count)
        return max(1.0, floor(avgMove * 3.0))
    }

    internal static func computeFastMoveDefaultPercent(
        fiveMinuteBars: [Bar],
        schedule: SessionSchedule
    ) -> Double {
        guard fiveMinuteBars.count >= 2 else { return 1.5 }
        let tradeDates = fiveMinuteBars.map { schedule.tradeDate(at: $0.timestamp) }
        let uniqueDates = Array(Set(tradeDates)).sorted()
        let lastFiveDates = Set(uniqueDates.suffix(5))

        var maxMove = 0.0
        for i in 1..<fiveMinuteBars.count {
            let td = tradeDates[i]
            guard lastFiveDates.contains(td), tradeDates[i - 1] == td else { continue }
            let prevClose = fiveMinuteBars[i - 1].close
            guard prevClose > 0 else { continue }
            let move = abs(fiveMinuteBars[i].close / prevClose - 1.0) * 100.0
            if move > maxMove {
                maxMove = move
            }
        }
        guard maxMove > 0 else { return 1.5 }
        return max(0.5, floor(maxMove * 2.0) / 2.0)
    }

    private func buildCells(
        from list: [AlertKindSpec],
        allowedTwinIds: Set<AlertKindId>? = nil
    ) -> [AlertGridCellSpec] {
        var consumed = Set<AlertKindId>()
        var cells: [AlertGridCellSpec] = []
        for item in list {
            guard !consumed.contains(item.id) else { continue }
            consumed.insert(item.id)
            if let twinId = item.twinId,
               (allowedTwinIds == nil || allowedTwinIds?.contains(twinId) == true),
               let twinSpec = specsById[twinId],
               !consumed.contains(twinId) {
                consumed.insert(twinId)
                cells.append(AlertGridCellSpec(primary: item, twin: twinSpec))
            } else {
                cells.append(AlertGridCellSpec(primary: item))
            }
        }
        return cells
    }

    private static func fallbackSpec(for id: AlertKindId) -> AlertKindSpec {
        defaultSpecs.first(where: { $0.id == id })
            ?? AlertKindSpec(
                id: id,
                group: .price,
                family: .priceLevel,
                baseTitle: id.rawValue,
                supportsHistoricalPreview: false,
                ibStatus: .seen
            )
    }
}

// MARK: - Default 33-Cell / 44-Kind Data Table (ALERTS2.md & alertwin.js)

extension AlertKindCatalog {
    private static var priceField: AlertFieldSpec {
        .number(step: 0.05, decimals: 2, minimum: 0.01)
    }

    private static func percentField(step: Double = 0.5, decimals: Int = 1, min: Double = 0.1, max: Double? = nil) -> AlertFieldSpec {
        .number(step: step, decimals: decimals, minimum: min, maximum: max, suffix: "%")
    }

    /// How far a price falls, or a share of what there is: nothing loses 100 % or more and goes on, so such an alert could
    /// never sound.
    private static var fallField: AlertFieldSpec { percentField(max: 99.9) }

    private static func usdField(step: Double = 500) -> AlertFieldSpec {
        .number(step: step, decimals: 0, isUSD: true)
    }

    private static func dirField(upLabel: String, downLabel: String) -> AlertFieldSpec {
        .picker(options: [
            AlertPickerOption(id: "up", label: upLabel),
            AlertPickerOption(id: "down", label: downLabel)
        ])
    }

    private static var intervalField: AlertFieldSpec {
        .picker(options: [
            AlertPickerOption(id: "5m", label: "5-minute"),
            AlertPickerOption(id: "1h", label: "1-hour")
        ])
    }

    private static var windowField: AlertFieldSpec {
        .picker(options: [
            AlertPickerOption(id: "5", label: "5 minutes"),
            AlertPickerOption(id: "3", label: "3 minutes")
        ])
    }

    /// Complete `ALERTS2.md` catalog table (`44` items forming `33` grouped cells).
    public static let defaultSpecs: [AlertKindSpec] = [
        // ── Price (5 items -> 3 cells)
        AlertKindSpec(
            id: .risesAbove,
            group: .price,
            family: .priceLevel,
            baseTitle: "Rises Above",
            twinId: .fallsBelow,
            fields: [.value: priceField],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .fallsBelow,
            group: .price,
            family: .priceLevel,
            baseTitle: "Falls Below",
            fields: [.value: priceField],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .bidRisesAbove,
            group: .price,
            family: .priceLevel,
            baseTitle: "Bid Rises Above",
            twinId: .askFallsBelow,
            fields: [.value: priceField],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the preview has trade prices only. IB keeps bid history too, so the app could count it.",
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .askFallsBelow,
            group: .price,
            family: .priceLevel,
            baseTitle: "Ask Falls Below",
            fields: [.value: priceField],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the preview has trade prices only. IB keeps ask history too, so the app could count it.",
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .entersRange,
            group: .price,
            family: .priceRange,
            baseTitle: "Enters a Range",
            fields: [.low: priceField, .high: priceField],
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: false
        ),

        // ── Today (5 items -> 3 cells)
        AlertKindSpec(
            id: .upMoreThanPct,
            group: .today,
            family: .dayMove,
            baseTitle: "Up More Than",
            twinId: .downMoreThanPct,
            fields: [.value: percentField(step: 0.5, decimals: 1)],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .downMoreThanPct,
            group: .today,
            family: .dayMove,
            baseTitle: "Down More Than",
            fields: [.value: fallField],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .breaksTodayHigh,
            group: .today,
            family: .dayExtreme,
            baseTitle: "Breaks Today\u{2019}s High",
            twinId: .breaksTodayLow,
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .breaksTodayLow,
            group: .today,
            family: .dayExtreme,
            baseTitle: "Breaks Today\u{2019}s Low",
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .crossesPreviousClose,
            group: .today,
            family: .priceCross,
            baseTitle: "Crosses Previous Close",
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),

        // ── Fast Move (4 items -> 2 cells)
        AlertKindSpec(
            id: .fastRise,
            group: .fastMove,
            family: .fastMove,
            baseTitle: "Fast Rise",
            twinId: .fastFall,
            fields: [
                .value: percentField(step: 0.5, decimals: 1),
                .windowMinutes: windowField
            ],
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .fastFall,
            group: .fastMove,
            family: .fastMove,
            baseTitle: "Fast Fall",
            fields: [
                .value: fallField,
                .windowMinutes: windowField
            ],
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .pullbackFromHigh,
            group: .fastMove,
            family: .pullback,
            baseTitle: "Pulls Back From High",
            twinId: .bounceFromLow,
            fields: [.value: fallField],
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .bounceFromLow,
            group: .fastMove,
            family: .pullback,
            baseTitle: "Bounces From Low",
            fields: [.value: percentField(step: 0.5, decimals: 1)],
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: true
        ),

        // ── Volume (5 items -> 4 cells)
        AlertKindSpec(
            id: .volumeAbove,
            group: .volume,
            family: .cumulativeVolume,
            baseTitle: "Volume Above",
            fields: [.value: .number(step: 10_000_000, decimals: 0, minimum: 1, isCompactBig: true)],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .usualFiveMinVolume,
            group: .volume,
            family: .usualSlotVolume,
            baseTitle: "2\u{00D7} Usual Volume",
            fields: [.value: .number(step: 0.5, decimals: 1, minimum: 1.5, suffix: "\u{00D7}")],
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .turnoverAbove,
            group: .volume,
            family: .cumulativeVolume,
            baseTitle: "Turnover Above",
            fields: [.value: .number(step: 1_000_000_000, decimals: 0, minimum: 1, isUSD: true, isCompactBig: true)],
            supportsHistoricalPreview: true,
            ibStatus: .documentedUntested,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .bidSizeAbove,
            group: .volume,
            family: .bookSize,
            baseTitle: "Bid Size Above",
            twinId: .askSizeAbove,
            fields: [.value: .number(step: 1_000, decimals: 0, minimum: 100)],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: bars carry no sizes. Keel watches IB\u{2019}s live bid size.",
            ibStatus: .documentedUntested,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .askSizeAbove,
            group: .volume,
            family: .bookSize,
            baseTitle: "Ask Size Above",
            fields: [.value: .number(step: 1_000, decimals: 0, minimum: 100)],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: bars carry no sizes. Keel watches IB\u{2019}s live ask size.",
            ibStatus: .documentedUntested,
            requiresLiveData: true
        ),

        // ── Indicators (6 items -> 6 cells)
        AlertKindSpec(
            id: .movingAverage,
            group: .indicators,
            family: .indicator,
            baseTitle: "MA",
            tooltip: "The price crosses a moving average",
            fields: [
                .direction: dirField(upLabel: "crosses above", downLabel: "crosses below"),
                .period: .number(step: 1, decimals: 0, minimum: 2, maximum: 50)
            ],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .exponentialMovingAverage,
            group: .indicators,
            family: .indicator,
            baseTitle: "EMA",
            tooltip: "The price crosses an exponential moving average",
            fields: [
                .direction: dirField(upLabel: "crosses above", downLabel: "crosses below"),
                .period: .number(step: 1, decimals: 0, minimum: 2, maximum: 50)
            ],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .rsi,
            group: .indicators,
            family: .indicator,
            baseTitle: "RSI",
            tooltip: "RSI 14 rises above 70 or falls below 30",
            fields: [
                .direction: dirField(upLabel: "rises above", downLabel: "falls below"),
                .value: .number(step: 5, decimals: 0, minimum: 5, maximum: 95),
                .interval: intervalField
            ],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .macd,
            group: .indicators,
            family: .indicator,
            baseTitle: "MACD",
            tooltip: "MACD 12, 26, 9 golden or death cross",
            fields: [
                .direction: dirField(upLabel: "golden cross", downLabel: "death cross"),
                .interval: intervalField
            ],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .bollinger,
            group: .indicators,
            family: .indicator,
            baseTitle: "BOLL",
            tooltip: "The price touches the upper or lower Bollinger band (20, 2)",
            fields: [
                .direction: dirField(upLabel: "upper", downLabel: "lower"),
                .interval: intervalField
            ],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .kdj,
            group: .indicators,
            family: .indicator,
            baseTitle: "KDJ",
            tooltip: "K crosses D (9, 3, 3)",
            fields: [
                .direction: dirField(upLabel: "crosses above", downLabel: "crosses below"),
                .interval: intervalField
            ],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: true
        ),

        // ── My Position (5 items -> 4 cells)
        AlertKindSpec(
            id: .backToMyCost,
            group: .myPosition,
            family: .priceLevel,
            baseTitle: "Back to My Cost",
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .positionPnLAbove,
            group: .myPosition,
            family: .pnl,
            baseTitle: "P&L Above",
            twinId: .positionPnLBelow,
            fields: [.value: usdField(step: 500)],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .positionPnLBelow,
            group: .myPosition,
            family: .pnl,
            baseTitle: "P&L Below",
            fields: [.value: usdField(step: 500)],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .nearMyStop,
            group: .myPosition,
            family: .priceLevel,
            baseTitle: "Near My Stop",
            fields: [.value: percentField(step: 0.5, decimals: 1)],
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .losesMoreThanToday,
            group: .myPosition,
            family: .pnl,
            baseTitle: "Loses More Than Today",
            fields: [.value: usdField(step: 500)],
            supportsHistoricalPreview: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),

        // ── Option (8 items -> 6 cells)
        AlertKindSpec(
            id: .stockNearStrike,
            group: .option,
            family: .nearStrike,
            baseTitle: "Stock Near the Strike",
            fields: [.value: percentField(step: 0.5, decimals: 1)],
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .stockCrossesBreakeven,
            group: .option,
            family: .priceCross,
            baseTitle: "Stock Crosses Breakeven",
            supportsHistoricalPreview: true,
            ibStatus: .computedByKeel,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .deltaBeyond,
            group: .option,
            family: .delta,
            baseTitle: "Delta Beyond",
            fields: [.value: .number(step: 0.05, decimals: 2, minimum: -0.99, maximum: 0.99, isSigned: true)],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: IB has no history of greeks. Keel watches the live delta.",
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .impliedVolAbove,
            group: .option,
            family: .impliedVolatility,
            baseTitle: "IV Above",
            twinId: .impliedVolBelow,
            fields: [.value: percentField(step: 1, decimals: 0, min: 1)],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the preview has no option history.",
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .impliedVolBelow,
            group: .option,
            family: .impliedVolatility,
            baseTitle: "IV Below",
            fields: [.value: percentField(step: 1, decimals: 0, min: 1)],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the preview has no option history.",
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .daysBeforeExpiry,
            group: .option,
            family: .expiry,
            baseTitle: "Days Before It Expires",
            fields: [.value: .number(step: 1, decimals: 0, minimum: 1, maximum: 60, suffix: " days")],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: it sounds once, on that day.",
            ibStatus: .computedByKeel,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .optionPriceAbove,
            group: .option,
            family: .priceLevel,
            baseTitle: "Option Price Above",
            twinId: .optionPriceBelow,
            fields: [.value: priceField],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the preview has no option history.",
            ibStatus: .seen,
            requiresLiveData: true
        ),
        AlertKindSpec(
            id: .optionPriceBelow,
            group: .option,
            family: .priceLevel,
            baseTitle: "Option Price Below",
            fields: [.value: priceField],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the preview has no option history.",
            ibStatus: .seen,
            requiresLiveData: true
        ),

        // ── Account (3 items -> 2 cells)
        AlertKindSpec(
            id: .accountDayPnLAbove,
            group: .account,
            family: .pnl,
            baseTitle: "Today\u{2019}s P&L Above",
            twinId: .accountDayPnLBelow,
            fields: [.value: usdField(step: 500)],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the account has no intraday history.",
            allowedOnAccountSubject: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .accountDayPnLBelow,
            group: .account,
            family: .pnl,
            baseTitle: "Today\u{2019}s P&L Below",
            fields: [.value: usdField(step: 500)],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the account has no intraday history.",
            allowedOnAccountSubject: true,
            ibStatus: .seen,
            requiresLiveData: false
        ),
        AlertKindSpec(
            id: .marginCushionBelow,
            group: .account,
            family: .cushion,
            baseTitle: "Margin Cushion Below",
            fields: [.value: percentField(step: 5, decimals: 0, min: 1, max: 99)],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: the account has no intraday history.",
            allowedOnAccountSubject: true,
            ibStatus: .seen,
            requiresLiveData: false,
            fixedQuietMinutes: 15
        ),

        // ── Events (3 items -> 3 cells)
        AlertKindSpec(
            id: .haltedOrResumed,
            group: .events,
            family: .halt,
            baseTitle: "Halted or Resumed",
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: bars do not show halts. Keel watches what IBKR says about halts.",
            ibStatus: .documentedUntested,
            requiresLiveData: true,
            fixedQuietMinutes: 0
        ),
        AlertKindSpec(
            id: .newHeadline,
            group: .events,
            family: .news,
            baseTitle: "New Headline",
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: Keel does not count headlines in the preview.",
            ibStatus: .documentedUntested,
            requiresLiveData: false,
            fixedQuietMinutes: 1
        ),
        AlertKindSpec(
            id: .reminderAtTime,
            group: .events,
            family: .reminder,
            baseTitle: "At a Time",
            fields: [
                .value: .picker(options: AlertReminderTiming.allCases.map {
                    AlertPickerOption(id: $0.rawValue, label: $0.sentencePhrase)
                })
            ],
            supportsHistoricalPreview: false,
            noPreviewReason: "No count: a time comes once a day.",
            allowedOnAccountSubject: true,
            ibStatus: .computedByKeel,
            requiresLiveData: false
        )
    ]
}
