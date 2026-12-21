import Foundation

/// Fixed section headers of Keel's single flat 18-entry order-type pop-up menu (`ORDER-WINDOW-TYPES.md` §1.1, D1, D21).
public enum OrderMenuGroup: String, Sendable, Hashable, Codable, CaseIterable {
    case basic
    case stops
    case trailing
    case touched
    case auction
    case pegged

    /// Title-case section header shown in the pop-up menu.
    public var label: String {
        switch self {
        case .basic: return "Basic"
        case .stops: return "Stops"
        case .trailing: return "Trailing"
        case .touched: return "If Touched"
        case .auction: return "Open and Close"
        case .pegged: return "Pegged"
        }
    }
}

/// Form field identifiers from the order-window field catalogue (`ORDER-WINDOW-TYPES.md` §2.1, `F1`–`F8`).
public enum OrderFieldKind: String, Sendable, Hashable, Codable, CaseIterable {
    /// `F1`: Limit price (`Order.lmtPrice`).
    case limitPrice = "lmt"
    /// `F2`: Stop price (`Order.auxPrice`).
    case stopPrice = "stp"
    /// `F3`: Trigger price (`Order.auxPrice`).
    case triggerPrice = "trg"
    /// `F4`: Trailing amount or percentage (`Order.auxPrice` or `Order.trailingPercent`).
    case trailing = "trail"
    /// `F5`: Initial trailing stop or trigger (`Order.trailStopPrice`, "Starts at").
    case initialStart = "start"
    /// `F6`: Limit offset past the trailing stop (`Order.lmtPriceOffset`).
    case limitOffset = "lmtOffset"
    /// `F7`: Pegged or snap offset (`Order.auxPrice`, or `Order.percentOffset` on Relative).
    case pegOffset = "offset"
    /// `F8`: Optional price cap (`Order.lmtPrice` on MidPrice and Relative).
    case priceCap = "cap"

    /// Default UI field label (`ORDER-WINDOW-TYPES.md` §2.1).
    public var label: String {
        switch self {
        case .limitPrice: return "Limit price"
        case .stopPrice: return "Stop price"
        case .triggerPrice: return "Trigger price"
        case .trailing: return "Trailing amount"
        case .initialStart: return "Starts at"
        case .limitOffset: return "Limit offset"
        case .pegOffset: return "Offset"
        case .priceCap: return "Price cap"
        }
    }

    /// IB wire field name(s) corresponding to this form field.
    public var ibFieldDescription: String {
        switch self {
        case .limitPrice: return "lmtPrice"
        case .stopPrice: return "auxPrice"
        case .triggerPrice: return "auxPrice"
        case .trailing: return "auxPrice or trailingPercent"
        case .initialStart: return "trailStopPrice"
        case .limitOffset: return "lmtPriceOffset"
        case .pegOffset: return "auxPrice, or percentOffset (Relative)"
        case .priceCap: return "lmtPrice"
        }
    }
}

/// Opening or closing auction participation for `Open and Close` menu entries.
public enum OrderAuctionKind: String, Sendable, Hashable, Codable, CaseIterable {
    case opening = "open"
    case closing = "close"
}

/// Documentation standing of an order type (`ORDER-TYPES.md` §5.1, `ORDER-WINDOW-TYPES.md` §3).
public enum OrderTypeEvidence: String, Sendable, Hashable, Codable, CaseIterable {
    /// Documented in IB's official TWS API order-type pages.
    case documented
    /// Accepted on IB's paper Gateway (`OrderType.java` enum exists, no TWS API documentation page).
    case paper
}

/// Availability of a menu entry on the single-leg US equity option ticket (`ORDER-WINDOW-TYPES.md` §1.4).
public enum OptionTypeAvailability: Sendable, Hashable, Codable {
    /// Enabled on the option ticket (the 10 option types).
    case supported
    /// Permanently unavailable for US equity options routed `SMART`, dimmed with reason.
    case unsupported(reason: String)
    /// Accepted for stocks on paper only; dimmed on the option ticket pending an option test.
    case pendingOptionTest(reason: String)

    public var isSupported: Bool {
        if case .supported = self { return true }
        return false
    }

    public var dimmedReason: String? {
        switch self {
        case .supported:
            return nil
        case .unsupported(let reason), .pendingOptionTest(let reason):
            return reason
        }
    }
}

/// Order types offered for multi-leg (`BAG`) option and stock-option combination spreads (`ORDER-TYPES.md` §4 & §5.1).
public enum ComboOrderKind: String, Sendable, Hashable, Codable, CaseIterable {
    case limit = "LMT"
    case market = "MKT"

    public var label: String {
        switch self {
        case .limit: return "Combo Limit"
        case .market: return "Combo Market"
        }
    }

    public var apiOrderType: String { rawValue }

    /// `BAG` combos routed `SMART` take `DAY`, `GTC`, `GTD`, `IOC` (no `FOK` or `OPG`).
    public static let allowedTifs: [TimeInForce] = [.day, .gtc, .ioc, .gtd]
}

/// Canonical identifier for the 18 entries of Keel's order-type menu in fixed menu order (`ORDER-WINDOW-TYPES.md` §1.3).
///
/// `Market on Open` (`MKT+OPG`) and `Limit on Open` (`LMT+OPG`) are derived from the stored `(orderType, tif)` pair (`MKT`/`LMT` with `OPG`), never stored as separate wire `orderType` strings (`ORDER-WINDOW-TYPES.md` §7).
public enum OrderMenuEntryId: String, Sendable, Hashable, Codable, CaseIterable {
    // 1. Basic (4)
    case limit = "LMT"
    case market = "MKT"
    case marketToLimit = "MTL"
    case midPrice = "MIDPRICE"
    // 2. Stops (2)
    case stop = "STP"
    case stopLimit = "STP LMT"
    // 3. Trailing (3)
    case trailingStop = "TRAIL"
    case trailingStopLimit = "TRAIL LIMIT"
    case trailingMarketIfTouched = "TRAIL MIT"
    // 4. If Touched (2)
    case marketIfTouched = "MIT"
    case limitIfTouched = "LIT"
    // 5. Open and Close (4)
    case marketOnOpen = "MKT+OPG"
    case limitOnOpen = "LMT+OPG"
    case marketOnClose = "MOC"
    case limitOnClose = "LOC"
    // 6. Pegged (3)
    case relative = "REL"
    case snapToMidpoint = "SNAP MID"
    case snapToMarket = "SNAP MKT"

    /// Derives the menu entry ID from a stored `(orderType, tif)` pair (`ORDER-WINDOW-TYPES.md` §7).
    ///
    /// Returns `nil` when `orderType` is not one of the 18 menu types (note: `"MKT+OPG"` and `"LMT+OPG"` are menu IDs, not stored IB `orderType` values).
    public static func derive(orderType: String, tif: TimeInForce) -> OrderMenuEntryId? {
        let normalized = Self.canonicalAPIOrderType(orderType)
        if tif == .opg {
            if normalized == "MKT" { return .marketOnOpen }
            if normalized == "LMT" { return .limitOnOpen }
        }
        guard normalized != "MKT+OPG", normalized != "LMT+OPG" else {
            return nil
        }
        return OrderMenuEntryId(rawValue: normalized)
    }

    /// Normalizes IB `ContractDetails.orderTypes` / `OrderType.java` aliases (such as `MIDPX`, `STPLMT`, `TRAILLMT`, `SNAPMID`, `SNAPMKT`, `TRAILMIT`) to Keel's canonical API `orderType` string.
    public static func canonicalAPIOrderType(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch trimmed {
        case "LIMIT": return "LMT"
        case "MARKET": return "MKT"
        case "STOP": return "STP"
        case "STOP LIMIT", "STOPLIMIT", "STOPLMT", "STPLMT": return "STP LMT"
        case "RELATIVE": return "REL"
        case "TRAILING STOP": return "TRAIL"
        case "TRAILLMT", "TRAILLIMIT": return "TRAIL LIMIT"
        case "TRAILMIT": return "TRAIL MIT"
        case "MIDPX": return "MIDPRICE"
        case "MKT TO LMT", "MKTTOLMT": return "MTL"
        case "MKT CLS", "MKTCLS": return "MOC"
        case "LMT CLS", "LMTCLS": return "LOC"
        case "SNAPMID": return "SNAP MID"
        case "SNAPMKT": return "SNAP MKT"
        default: return trimmed
        }
    }

    /// Stored IB wire `orderType` string (`"MKT"` for `.marketOnOpen`, `"LMT"` for `.limitOnOpen`).
    public var apiOrderType: String {
        switch self {
        case .marketOnOpen: return "MKT"
        case .limitOnOpen: return "LMT"
        default: return rawValue
        }
    }

    /// Required `TimeInForce` when this entry defines a `(type, OPG)` pair (`nil` for all non-OPG entries).
    public var forcedTif: TimeInForce? {
        switch self {
        case .marketOnOpen, .limitOnOpen:
            return .opg
        default:
            return nil
        }
    }

    /// Full metadata entry for this identifier.
    public var entry: OrderMenuEntry {
        OrderMenu.entry(for: self)
    }
}

/// Complete specification of one entry in Keel's 18-item order-type menu (`ORDER-WINDOW-TYPES.md` §1–§4, §11.2).
public struct OrderMenuEntry: Sendable, Hashable, Codable, Identifiable {
    public let id: OrderMenuEntryId
    public let group: OrderMenuGroup
    public let label: String
    public let typedWord: String
    public let phrase: String
    public let chip: String
    public let apiOrderType: String
    public let forcedTif: TimeInForce?
    public let buyNote: String
    public let sellNote: String
    public let optionTriggerNote: String?
    public let paperNote: String?
    public let fields: [OrderFieldKind]
    public let optionAvailability: OptionTypeAvailability
    public let isRegularHoursOnly: Bool
    public let hasExtendedHoursUnrecordedNote: Bool
    public let allowedStockTifs: [TimeInForce]
    public let allowedOptionTifs: [TimeInForce]
    public let bracketInertReason: String?
    public let allowsStockSendCondition: Bool
    public let allowsOptionSendCondition: Bool
    public let allowsStockCancelCondition: Bool
    public let allowsOptionCancelCondition: Bool
    public let allowsAdaptiveAlgo: Bool
    public let allowsIceberg: Bool
    public let allowsAdjustableStop: Bool
    public let auctionKind: OrderAuctionKind?
    public let evidence: OrderTypeEvidence

    /// Whether this entry is enabled on the single-leg US equity option ticket (10 of the 18).
    public var isSupportedForOptions: Bool {
        optionAvailability.isSupported
    }

    /// Verbatim dimmed reason shown on the option ticket when `isSupportedForOptions == false`.
    public var optionDimmedReason: String? {
        optionAvailability.dimmedReason
    }

    /// True when the entry takes no primary fixed price/stop/trigger/start input.
    public var hasNoFixedPriceField: Bool {
        !fields.contains { field in
            switch field {
            case .limitPrice, .stopPrice, .triggerPrice, .initialStart:
                return true
            case .trailing, .limitOffset, .pegOffset, .priceCap:
                return false
            }
        }
    }

    /// One-line description shown as the entry's help tag and below the Order type pop-up (`ORDER-WINDOW-TYPES.md` §1.3 & §1.4).
    public func note(for side: OrderSide, isOption: Bool = false) -> String {
        let base = (side == .sell) ? sellNote : buyNote
        if isOption, let optionTriggerNote {
            return "\(base) \(optionTriggerNote)"
        }
        return base
    }

    public func allowsSendCondition(isOption: Bool) -> Bool {
        isOption ? allowsOptionSendCondition : allowsStockSendCondition
    }

    public func allowsCancelCondition(isOption: Bool) -> Bool {
        isOption ? allowsOptionCancelCondition : allowsStockCancelCondition
    }
}

/// Static catalogue of Keel's 18 stock/ETF order types, 10 option order types, and `BAG` combo rules (`ORDER-TYPES.md`, `ORDER-WINDOW-TYPES.md`).
public enum OrderMenu: Sendable {
    // MARK: - Verbatim Menu Copy Constants (`ORDER-WINDOW-TYPES.md` §1.4, §1.5, §2.4, §3)

    public static let pendingOptionTestReason =
        "Not for options yet: IB has accepted it for stocks only. It waits for a test on an option."
    public static let optionDefaultTriggerNote =
        "Triggers on the bid and ask (IBKR's default for options)."
    public static let paperAcceptedNote =
        "Not in IB's API documentation. IB accepted it on a paper account; the IB preview checks it before anything is sent."
    public static let reviewCheckedByPaperValue =
        "The IB preview. This type is not in IB's API documentation."
    public static let workingOrderKeepsTypeReason =
        "A working order keeps its order type: cancel it and place a new order to change it."
    public static let notOfferedForContractReason =
        "Not offered by IBKR for this contract."
    public static let fokLimitAndMarketOnlyTypeMenuReason =
        "Fill or kill takes Limit and Market orders only. Choose another time in force first."
    public static let fokLimitAndMarketOnlyMirrorReason =
        "Fill or kill takes Limit and Market orders only."
    public static let bracketInertMenuTrailingReason =
        "Turn off Stop and target first: a trailing order is already an exit."
    public static let bracketInertMenuOpeningReason =
        "Turn off Stop and target first: it cannot be attached to an opening-auction order."
    public static let bracketMirrorTrailingReason =
        "A trailing order is already an exit: attach a stop and target to an entry order."
    public static let bracketMirrorOpeningReason =
        "A stop and target cannot be attached to an opening-auction order."

    /// Six section groups in fixed menu order.
    public static let groups: [OrderMenuGroup] = OrderMenuGroup.allCases

    /// All 18 entries in fixed menu order (`ORDER-WINDOW-TYPES.md` §1.3).
    public static let entries: [OrderMenuEntry] = [
        makeEntry(
            id: .limit,
            group: .basic,
            label: "Limit",
            typedWord: "lmt",
            phrase: "a limit order",
            chip: "LMT",
            fields: [.limitPrice],
            optionAvailability: .supported,
            hoursProfile: .extendedAllowed,
            evidence: .documented,
            note: "Fills at your price or better."
        ),
        makeEntry(
            id: .market,
            group: .basic,
            label: "Market",
            typedWord: "mkt",
            phrase: "a market order",
            chip: "MKT",
            fields: [],
            optionAvailability: .supported,
            hoursProfile: .extendedAllowed,
            evidence: .documented,
            note: "Fills at once at whatever price is there."
        ),
        makeEntry(
            id: .marketToLimit,
            group: .basic,
            label: "Market to Limit",
            typedWord: "mtl",
            phrase: "a market-to-limit order",
            chip: "MTL",
            fields: [],
            optionAvailability: .supported,
            hoursProfile: .regularOnly,
            evidence: .documented,
            note: "Fills at the best price there is; what is left waits as a limit at that price."
        ),
        makeEntry(
            id: .midPrice,
            group: .basic,
            label: "MidPrice",
            typedWord: "midprice",
            phrase: "a MidPrice order",
            chip: "MID",
            fields: [.priceCap],
            optionAvailability: .unsupported(reason: "MidPrice is for stocks and ETFs only."),
            hoursProfile: .regularOnly,
            evidence: .documented,
            note: "IB works it at the midpoint of the bid and ask, or better. Price cap optional."
        ),
        makeEntry(
            id: .stop,
            group: .stops,
            label: "Stop",
            typedWord: "stp",
            phrase: "a stop",
            chip: "STP",
            fields: [.stopPrice],
            optionAvailability: .supported,
            hoursProfile: .extendedWithUnrecordedNote,
            evidence: .documented,
            note: "Becomes a market order when the stop price trades."
        ),
        makeEntry(
            id: .stopLimit,
            group: .stops,
            label: "Stop Limit",
            typedWord: "stp lmt",
            phrase: "a stop limit",
            chip: "STP LMT",
            fields: [.stopPrice, .limitPrice],
            optionAvailability: .supported,
            hoursProfile: .extendedAllowed,
            evidence: .documented,
            note: "Becomes a limit order when the stop price trades."
        ),
        makeEntry(
            id: .trailingStop,
            group: .trailing,
            label: "Trailing Stop",
            typedWord: "trail",
            phrase: "a trailing stop",
            chip: "TRAIL",
            fields: [.trailing, .initialStart],
            optionAvailability: .supported,
            hoursProfile: .extendedWithUnrecordedNote,
            evidence: .documented,
            note: "A stop that follows the price by an amount or a percentage."
        ),
        makeEntry(
            id: .trailingStopLimit,
            group: .trailing,
            label: "Trailing Stop Limit",
            typedWord: "trail offset",
            phrase: "a trailing stop limit",
            chip: "TRAIL LMT",
            fields: [.trailing, .initialStart, .limitOffset],
            optionAvailability: .supported,
            hoursProfile: .extendedWithUnrecordedNote,
            evidence: .documented,
            note: "A trailing stop that becomes a limit order, a set amount past the stop."
        ),
        makeEntry(
            id: .trailingMarketIfTouched,
            group: .trailing,
            label: "Trailing Market if Touched",
            typedWord: "trail mit",
            phrase: "a trailing market-if-touched order",
            chip: "TRAIL MIT",
            fields: [.trailing, .initialStart],
            optionAvailability: .pendingOptionTest(reason: pendingOptionTestReason),
            hoursProfile: .regularOnly,
            evidence: .paper,
            buyNote: "Buys on a dip: the trigger follows the price up and sends a market order when the price falls back by your amount.",
            sellNote: "Sells on a bounce: the trigger follows the price down and sends a market order when the price rises back by your amount."
        ),
        makeEntry(
            id: .marketIfTouched,
            group: .touched,
            label: "Market if Touched",
            typedWord: "mit",
            phrase: "a market-if-touched order",
            chip: "MIT",
            fields: [.triggerPrice],
            optionAvailability: .supported,
            hoursProfile: .regularOnly,
            evidence: .documented,
            buyNote: "Becomes a market order when the price falls to your trigger.",
            sellNote: "Becomes a market order when the price rises to your trigger."
        ),
        makeEntry(
            id: .limitIfTouched,
            group: .touched,
            label: "Limit if Touched",
            typedWord: "lit",
            phrase: "a limit-if-touched order",
            chip: "LIT",
            fields: [.triggerPrice, .limitPrice],
            optionAvailability: .supported,
            hoursProfile: .extendedWithUnrecordedNote,
            evidence: .documented,
            buyNote: "Becomes a limit order when the price falls to your trigger.",
            sellNote: "Becomes a limit order when the price rises to your trigger."
        ),
        makeEntry(
            id: .marketOnOpen,
            group: .auction,
            label: "Market on Open",
            typedWord: "moo",
            phrase: "a market-on-open order",
            chip: "MOO",
            fields: [],
            optionAvailability: .unsupported(
                reason: "Options cannot use Market on Open: IB refuses opening-auction orders for options routed SMART."
            ),
            hoursProfile: .regularOnly,
            evidence: .documented,
            note: "Fills in the opening auction at the opening price."
        ),
        makeEntry(
            id: .limitOnOpen,
            group: .auction,
            label: "Limit on Open",
            typedWord: "loo",
            phrase: "a limit-on-open order",
            chip: "LOO",
            fields: [.limitPrice],
            optionAvailability: .unsupported(
                reason: "Options cannot use Limit on Open: IB refuses opening-auction orders for options routed SMART."
            ),
            hoursProfile: .regularOnly,
            evidence: .documented,
            note: "Fills in the opening auction at your price or better."
        ),
        makeEntry(
            id: .marketOnClose,
            group: .auction,
            label: "Market on Close",
            typedWord: "moc",
            phrase: "a market-on-close order",
            chip: "MOC",
            fields: [],
            optionAvailability: .unsupported(reason: "Options cannot use Market on Close."),
            hoursProfile: .regularOnly,
            evidence: .documented,
            note: "Fills in the closing auction at the closing price."
        ),
        makeEntry(
            id: .limitOnClose,
            group: .auction,
            label: "Limit on Close",
            typedWord: "loc",
            phrase: "a limit-on-close order",
            chip: "LOC",
            fields: [.limitPrice],
            optionAvailability: .unsupported(reason: "Options cannot use Limit on Close."),
            hoursProfile: .regularOnly,
            evidence: .documented,
            note: "Fills in the closing auction at your price or better."
        ),
        makeEntry(
            id: .relative,
            group: .pegged,
            label: "Relative",
            typedWord: "rel",
            phrase: "a relative order",
            chip: "REL",
            fields: [.pegOffset, .priceCap],
            optionAvailability: .supported,
            hoursProfile: .extendedWithUnrecordedNote,
            evidence: .documented,
            buyNote: "A limit that follows the bid, plus your offset. Price cap optional.",
            sellNote: "A limit that follows the ask, less your offset. Price cap optional."
        ),
        makeEntry(
            id: .snapToMidpoint,
            group: .pegged,
            label: "Snap to Midpoint",
            typedWord: "snap mid",
            phrase: "a snap-to-midpoint order",
            chip: "SNAP MID",
            fields: [.pegOffset],
            optionAvailability: .pendingOptionTest(reason: pendingOptionTestReason),
            hoursProfile: .extendedWithUnrecordedNote,
            evidence: .paper,
            buyNote: "A limit set once at the midpoint, less your offset, when IB receives it.",
            sellNote: "A limit set once at the midpoint, plus your offset, when IB receives it."
        ),
        makeEntry(
            id: .snapToMarket,
            group: .pegged,
            label: "Snap to Market",
            typedWord: "snap mkt",
            phrase: "a snap-to-market order",
            chip: "SNAP MKT",
            fields: [.pegOffset],
            optionAvailability: .pendingOptionTest(reason: pendingOptionTestReason),
            hoursProfile: .regularOnly,
            evidence: .paper,
            buyNote: "A limit set once at the ask, less your offset, when IB receives it.",
            sellNote: "A limit set once at the bid, plus your offset, when IB receives it."
        )
    ]

    private static let entriesById: [OrderMenuEntryId: OrderMenuEntry] =
        Dictionary(uniqueKeysWithValues: entries.map { ($0.id, $0) })

    /// The 10 entries enabled on the option ticket, in menu order (`ORDER-WINDOW-TYPES.md` §1.4).
    public static let optionSupportedEntries: [OrderMenuEntry] =
        entries.filter(\.isSupportedForOptions)

    /// The 8 entries dimmed in place on the option ticket, in menu order (`ORDER-WINDOW-TYPES.md` §1.4).
    public static let optionDimmedEntries: [OrderMenuEntry] =
        entries.filter { !$0.isSupportedForOptions }

    /// Looks up the full `OrderMenuEntry` for `id`.
    public static func entry(for id: OrderMenuEntryId) -> OrderMenuEntry {
        if let found = entriesById[id] {
            return found
        }
        return entries[0]
    }

    /// Derives the `OrderMenuEntry` for a stored `(orderType, tif)` pair (`MKT`/`LMT` + `OPG` -> `Market on Open` / `Limit on Open`).
    public static func entry(orderType: String, tif: TimeInForce) -> OrderMenuEntry? {
        guard let id = OrderMenuEntryId.derive(orderType: orderType, tif: tif) else {
            return nil
        }
        return entriesById[id]
    }

    /// Entries belonging to `group`, in fixed menu order.
    public static func entries(in group: OrderMenuGroup) -> [OrderMenuEntry] {
        entries.filter { $0.group == group }
    }

    /// Mac menu type-select (`ORDER-WINDOW-TYPES.md` §1.2): highlights the first non-inert entry whose label starts with `prefix`.
    public static func typeSelect(
        prefix: String,
        inertReasons: [OrderMenuEntryId: String] = [:]
    ) -> OrderMenuEntryId? {
        let query = prefix.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return nil }
        return entries.first { entry in
            inertReasons[entry.id] == nil && entry.label.lowercased().hasPrefix(query)
        }?.id
    }

    // MARK: - Internal Builder

    private enum HoursProfile {
        case extendedAllowed
        case extendedWithUnrecordedNote
        case regularOnly
    }

    private static let optionTriggerIds: Set<OrderMenuEntryId> = [
        .stop, .stopLimit, .trailingStop, .trailingStopLimit, .marketIfTouched, .limitIfTouched
    ]

    private static let stockSendConditionIds: Set<OrderMenuEntryId> = [
        .limit, .market, .midPrice, .relative, .snapToMidpoint, .snapToMarket
    ]

    private static let optionSendConditionIds: Set<OrderMenuEntryId> = [
        .limit, .market, .relative
    ]

    private static let adjustableStopIds: Set<OrderMenuEntryId> = [
        .stop, .stopLimit, .trailingStop, .trailingStopLimit
    ]

    private static func makeEntry(
        id: OrderMenuEntryId,
        group: OrderMenuGroup,
        label: String,
        typedWord: String,
        phrase: String,
        chip: String,
        fields: [OrderFieldKind],
        optionAvailability: OptionTypeAvailability,
        hoursProfile: HoursProfile,
        evidence: OrderTypeEvidence,
        note: String
    ) -> OrderMenuEntry {
        makeEntry(
            id: id,
            group: group,
            label: label,
            typedWord: typedWord,
            phrase: phrase,
            chip: chip,
            fields: fields,
            optionAvailability: optionAvailability,
            hoursProfile: hoursProfile,
            evidence: evidence,
            buyNote: note,
            sellNote: note
        )
    }

    private static func makeEntry(
        id: OrderMenuEntryId,
        group: OrderMenuGroup,
        label: String,
        typedWord: String,
        phrase: String,
        chip: String,
        fields: [OrderFieldKind],
        optionAvailability: OptionTypeAvailability,
        hoursProfile: HoursProfile,
        evidence: OrderTypeEvidence,
        buyNote: String,
        sellNote: String
    ) -> OrderMenuEntry {
        let forcedTif = id.forcedTif
        let isOpt = optionAvailability.isSupported
        let stockTifs: [TimeInForce]
        if forcedTif == .opg {
            stockTifs = [.opg]
        } else if id == .marketOnClose || id == .limitOnClose {
            stockTifs = [.day]
        } else {
            stockTifs = [.day, .gtc, .ioc, .gtd]
        }

        let optionTifs: [TimeInForce]
        if !isOpt {
            optionTifs = []
        } else if id == .limit || id == .market {
            optionTifs = [.day, .gtc, .ioc, .gtd, .fok]
        } else {
            optionTifs = [.day, .gtc, .ioc, .gtd]
        }

        let bracketMirror: String?
        if group == .trailing {
            bracketMirror = bracketMirrorTrailingReason
        } else if forcedTif == .opg {
            bracketMirror = bracketMirrorOpeningReason
        } else {
            bracketMirror = nil
        }

        let auction: OrderAuctionKind?
        if group == .auction {
            auction = (forcedTif == .opg) ? .opening : .closing
        } else {
            auction = nil
        }

        return OrderMenuEntry(
            id: id,
            group: group,
            label: label,
            typedWord: typedWord,
            phrase: phrase,
            chip: chip,
            apiOrderType: id.apiOrderType,
            forcedTif: forcedTif,
            buyNote: buyNote,
            sellNote: sellNote,
            optionTriggerNote: (isOpt && optionTriggerIds.contains(id)) ? optionDefaultTriggerNote : nil,
            paperNote: (evidence == .paper) ? paperAcceptedNote : nil,
            fields: fields,
            optionAvailability: optionAvailability,
            isRegularHoursOnly: hoursProfile == .regularOnly,
            hasExtendedHoursUnrecordedNote: hoursProfile == .extendedWithUnrecordedNote,
            allowedStockTifs: stockTifs,
            allowedOptionTifs: optionTifs,
            bracketInertReason: bracketMirror,
            allowsStockSendCondition: stockSendConditionIds.contains(id),
            allowsOptionSendCondition: optionSendConditionIds.contains(id),
            allowsStockCancelCondition: id == .limit || id == .midPrice,
            allowsOptionCancelCondition: id == .limit,
            allowsAdaptiveAlgo: id == .limit || id == .market,
            allowsIceberg: id == .limit,
            allowsAdjustableStop: adjustableStopIds.contains(id),
            auctionKind: auction,
            evidence: evidence
        )
    }
}

extension Order {
    /// Derived 18-entry menu identifier for this stored order (`MKT` + `OPG` -> `.marketOnOpen`, `LMT` + `OPG` -> `.limitOnOpen`).
    public var menuEntryId: OrderMenuEntryId? {
        OrderMenuEntryId.derive(orderType: orderType, tif: tif)
    }
}
