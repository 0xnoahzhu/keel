import Foundation
import KeelDomain
import KeelStorage

// The pieces an order window shows, as finished text (`TICKET.md`, `ticket.js`). `OrderTicketViewModel` builds them.

// MARK: - Inputs

extension OrderTicketEnvironment {
    /// PAPER, LIVE or DEMO, and what stands beside it: the account, or for the demo market that nothing is sent.
    var isLive: Bool { !isDemo && account.mode == .live }
    var modeTag: String { localizer.string(isDemo ? "toolbar.demo" : isLive ? "toolbar.live" : "toolbar.paper") }
    var accountText: String {
        isDemo ? localizer.string("account.demo.nothingSent") : localizer.format("ticket.account", account.accountId.masked)
    }
    /// What the preview is called: the one of the demo market does not come from IB.
    var previewName: String { localizer.string(isDemo ? "review.preview.demo" : "phrase.ibPreview") }
}

/// Everything the order window reads from the rest of the app at one moment.
public struct OrderTicketEnvironment: Sendable, Hashable {
    public var contract: Contract
    public var quote: Quote?
    /// The position in exactly this contract, if any.
    public var position: Position?
    public var account: AccountFigures
    public var schedule: SessionSchedule
    public var priceIncrementRule: PriceIncrementRule?
    public var serverVersion: Int?
    /// API order types IB lists for this contract; nil when not known yet.
    public var supportedOrderTypes: [String]?
    /// What IBKR said about trading the symbol 24/7; `nil` until it has answered, and then nothing is dimmed.
    public var aroundTheClock: AroundTheClockHours?
    /// IB's own words when the account cannot trade the contract.
    public var ineligibilityReason: String?
    public var gate: TradeActionGate
    public var now: Date
    /// Clock text (`"1:40 PM ET"`) of the moment the connection was lost.
    public var frozenSince: String?
    /// IB Gateway is there, and its own connection to IBKR is not (`A107`).
    public var areServersAway = false
    /// IBKR has named all positions. Before that nobody says that there is none (`A107`).
    public var arePositionsKnown = true
    /// IBKR has sent its list of open orders on this connection. `true` without a connection and in a replay (A114).
    var areOrdersKnown = true
    /// It has not come in ten seconds (`A116`).
    var areOrdersSilent = false
    /// The hours of this option are over: its prices are the last ones (A117).
    var areOptionsClosed = false
    /// The last price that Keel knows when the quote has none, and why IBKR sends none.
    var lastKnownPrice: LastKnownPrice?
    var reasonForNoPrice: String?
    /// The closing order of the open review waits for its cancels: nothing of it has left, and the sheet can be left (A114, point 5).
    var waitsForCancels = false
    public var isReplaying: Bool
    /// Keel's own market: DEMO, and nothing goes to IBKR.
    public var isDemo: Bool
    public var settings: KeelSettings
    /// Contracts an order condition can watch.
    public var conditionContracts: [Contract]
    /// Quotes for `conditionContracts`, by `Contract.id`.
    public var conditionQuotes: [String: Quote]
    /// The symbol of the condition editor that IBKR is asked about, with its answer; `nil` when nobody can be asked.
    public var conditionLookup: TicketSymbolLookup?
    public var localizer: Localizer
    /// Trading in this contract, or in the stock of this option, is halted now (`A102`).
    var isHalted = false
    /// How many of these contracts Keel has asked IBKR to exercise or to let lapse, and IBKR has not worked on yet.
    public var exercisesSentToday = 0
    /// The orders of this contract that IBKR has not confirmed, or whose answer was lost, by their names (A95).
    var ordersWithoutWord: [String] = []
    /// Those of them that turned out to have arrived while the review was open.
    var ordersArrivedBeside: [String] = []
    /// The calls of this symbol that were sold, and the shares and long calls behind them (A106, A109).
    var soldCallCover: SoldCallCover?
    /// The calls of this symbol in the account, for what a new sold call counts on (A118).
    var heldCalls: HeldCalls?
    /// The shares that an exercise buys or sells, and what else trades them (A114).
    var sharesBesideExercise = SharesBesideExercise()
    /// Whether all of that was today: it can also have been yesterday evening.
    var areExercisesOfToday = true
    /// When the price in `quote` came. Only a review asks for it (A87).
    public var quoteTime: Date?
    /// Schedule of the underlying stock when reviewing an option (`A180`); `nil` falls back to the stock's default schedule.
    var stockSchedule: SessionSchedule?

    public init(
        contract: Contract,
        quote: Quote? = nil,
        position: Position? = nil,
        account: AccountFigures,
        schedule: SessionSchedule? = nil,
        priceIncrementRule: PriceIncrementRule? = nil,
        serverVersion: Int? = nil,
        supportedOrderTypes: [String]? = nil,
        aroundTheClock: AroundTheClockHours? = nil,
        ineligibilityReason: String? = nil,
        gate: TradeActionGate = .allowed,
        now: Date,
        frozenSince: String? = nil,
        isReplaying: Bool = false,
        isDemo: Bool = false,
        settings: KeelSettings = KeelSettings(),
        conditionContracts: [Contract] = [],
        conditionQuotes: [String: Quote] = [:],
        localizer: Localizer = .english
    ) {
        self.contract = contract
        self.quote = quote
        self.position = position
        self.account = account
        let schedule = schedule ?? contract.sessionSchedule()
        self.schedule = aroundTheClock.map(schedule.applying(aroundTheClock:)) ?? schedule
        self.priceIncrementRule = priceIncrementRule
        self.serverVersion = serverVersion
        self.supportedOrderTypes = supportedOrderTypes
        self.aroundTheClock = aroundTheClock
        self.ineligibilityReason = ineligibilityReason
        self.gate = gate
        self.now = now
        self.frozenSince = frozenSince
        self.isReplaying = isReplaying
        self.isDemo = isDemo
        self.settings = settings
        self.conditionContracts = conditionContracts
        self.conditionQuotes = conditionQuotes
        self.localizer = localizer
    }

    public var isOption: Bool { contract.kind == .option }

    /// Words for this moment, in the user's language.
    public var phrases: TradingPhrases {
        var phrases = TradingPhrases(localizer: localizer, now: now)
        phrases.isOption = isOption
        return phrases
    }

    /// Units held in this contract; negative when short.
    public var heldQuantity: Decimal { position?.quantity ?? 0 }

    public func validationContext(isWorkingOrder: Bool) -> OrderValidationContext {
        OrderValidationContext(
            serverVersion: serverVersion,
            supportedOrderTypes: supportedOrderTypes,
            symbolSupportsEarly: aroundTheClock?.isTraded ?? true,
            isWorkingOrder: isWorkingOrder,
            ineligibilityReason: ineligibilityReason,
            schedule: schedule,
            optionHasExtendedHours: isOption ? schedule.hasExtendedSessions : nil
        )
    }
}

// MARK: - Shared Pieces

/// Direction of a figure. Colors follow the rise and fall setting in the views.
public enum TradingTone: String, Sendable, Hashable, Codable, CaseIterable {
    case up, down, neutral
}

/// One choice of a segmented control, a menu or a row of radio buttons.
public struct TicketOption: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let isSelected: Bool
    /// Why it cannot be chosen now; nil when it can.
    public let disabledReason: String?

    public init(id: String, title: String, isSelected: Bool = false, disabledReason: String? = nil) {
        self.id = id
        self.title = title
        self.isSelected = isSelected
        self.disabledReason = disabledReason
    }

    public var isEnabled: Bool { disabledReason == nil }
}

/// A line of text with a weight: a refusal is red, a note is grey.
public struct TicketNotice: Sendable, Hashable, Codable {
    public let text: String
    public let isRefusal: Bool
    /// Says something about the order without warning of it.
    public let isInformation: Bool

    public init(_ text: String, isRefusal: Bool = false, isInformation: Bool = false) {
        self.text = text
        self.isRefusal = isRefusal
        self.isInformation = isInformation
    }
}

/// Every field of the order window that takes typed text.
public enum OrderTicketField: String, Sendable, Hashable, Codable, CaseIterable {
    case size, limitPrice, stopPrice, triggerPrice, trailing, initialStop, limitOffset, offset, priceCap
    case bracketStop, bracketTarget, goodAfterTime, displaySize, adjustTrigger, adjustStop
}

/// A text field as it stands: what it shows, and what is wrong with it.
public struct TicketFieldState: Sendable, Hashable, Codable, Identifiable {
    public let id: OrderTicketField
    public let label: String
    public let text: String
    public let placeholder: String
    /// Grey line under the field.
    public let help: String
    public let error: String?
    /// The `$` and `%` choices beside a distance.
    public let units: [TicketOption]
    /// `Bid`, `Mid`, `Ask` under a limit; `25%`, `50%`, `All` under a size.
    public let quickPicks: [TicketOption]
    /// Why the field is read-only; nil when it can be edited.
    public let lockedReason: String?
    /// Short unit/zone tag drawn beside the input (e.g. `"HKT"`, `"Sat HKT"`, `"ET"` on `Good after`, `A162`).
    public var trailingLabel: String? = nil
    /// Secondary muted reference line directly under the input (e.g. `"10:00 AM ET, Fri, Dec 4"` when not in New York time, `A162`).
    public var referenceNote: String? = nil

    public init(
        id: OrderTicketField,
        label: String,
        text: String,
        placeholder: String = "",
        help: String = "",
        error: String? = nil,
        units: [TicketOption] = [],
        quickPicks: [TicketOption] = [],
        lockedReason: String? = nil,
        trailingLabel: String? = nil,
        referenceNote: String? = nil
    ) {
        self.id = id
        self.label = label
        self.text = text
        self.placeholder = placeholder
        self.help = help
        self.error = error
        self.units = units
        self.quickPicks = quickPicks
        self.lockedReason = lockedReason
        self.trailingLabel = trailingLabel
        self.referenceNote = referenceNote
    }
}

// MARK: - Sections

/// `Frozen`, `Delayed` or `Replay` beside the prices, with the reason.
public struct TicketMark: Sendable, Hashable, Codable {
    public let title: String
    public let help: String
}

public struct TicketHeaderSection: Sendable, Hashable, Codable {
    /// `"Buy NVDA"`, `"Modify: Buy limit 184.00"`.
    public let title: String
    public let companyName: String
    public let lastText: String
    public let changeText: String
    public let changeTone: TradingTone
    /// `"184.35 × 184.36"`.
    public let bidAskText: String
    public let sizesText: String
    public let modeTag: String
    public let isLive: Bool
    public let accountText: String
    public let marks: [TicketMark]
    /// `"IV 48.8% · Delta −0.16 · 7 days left"` for an option.
    public let optionFigures: String?
    /// Why this contract cannot be traded, or what a working order keeps.
    public let notice: TicketNotice?
}

public struct TicketSideSection: Sendable, Hashable, Codable {
    public let options: [TicketOption]
    /// `"Buying adds to the 600 NVDA you hold."`
    public let positionLine: String
}

public struct TicketSizeSection: Sendable, Hashable, Codable {
    /// `Shares`, `$`, `Risk $`; empty for options and for a working order.
    public let modes: [TicketOption]
    public let field: TicketFieldState
    /// `"= $18,436.00 at 184.36"`, or why there is no size yet.
    public let line: TicketNotice?
    /// Title of the button that attaches the stop `Risk $` needs; nil when it is not needed.
    public let addStopTitle: String?
}

public struct TicketTypeEntry: Sendable, Hashable, Codable, Identifiable {
    public let id: OrderMenuEntryId
    public let title: String
    public let isSelected: Bool
    public let disabledReason: String?

    public var isEnabled: Bool { disabledReason == nil }
}

public struct TicketTypeGroup: Sendable, Hashable, Codable, Identifiable {
    public let id: OrderMenuGroup
    public let title: String
    public let entries: [TicketTypeEntry]
}

public struct TicketTypeSection: Sendable, Hashable, Codable {
    public let title: String
    public let groups: [TicketTypeGroup]
    /// What the chosen type does, then what triggers it (options), then where the type comes from.
    public let notes: [String]
    /// The reason of an entry that was pressed but cannot be chosen, or what changed with the type.
    public let message: TicketNotice?
}

public struct TicketPriceSection: Sendable, Hashable, Codable {
    public let fields: [TicketFieldState]
    /// `"Stop now 181.50; it falls with the price and never rises."`
    public let summary: String
    public let priceStepText: String
}

public struct TicketBracketSection: Sendable, Hashable, Codable {
    public let title: String
    public let isOn: Bool
    public let disabledReason: String?
    public let fields: [TicketFieldState]
    /// `"−$369.00 at the stop · +$738.00 at the target (2.0 R)"`.
    public let outcomeText: String
    public let linkText: String
}

public struct TicketDateOption: Sendable, Hashable, Codable, Identifiable {
    public let date: TradeDate
    public let title: String
    /// `Fri`, and `11` below it, in the little calendar.
    public let weekday: String
    public let dayOfMonth: String
    public let isSelected: Bool

    public var id: String { date.yyyymmdd }
}

public struct TicketTimeInForceSection: Sendable, Hashable, Codable {
    public let options: [TicketOption]
    public let note: String
    /// Shown for `GTD` only.
    public let datesTitle: String
    public let dates: [TicketDateOption]
    public let datesNote: String
}

/// The trade-date bar of one trading-hours choice, with its words in the user's language (`HOURS-SPEC.md`).
public struct TicketCoverageBar: Sendable, Hashable, Codable {
    public struct Segment: Sendable, Hashable, Codable {
        public let kind: SessionKind
        public let title: String
        /// The name for a narrow piece of the bar, such as `"Pre"`.
        public let shortTitle: String
        public let from: Double
        public let to: Double
        public let isCovered: Bool
        /// `"Overnight, 9:00 PM to 4:00 AM ET"`, with a remark when the choice does not cover the session.
        public let help: String
    }

    public let segments: [Segment]
    public let ticks: [CoverageTick]
    /// Position of now from 0 to 1; nil when now lies outside this trade date.
    public let nowPosition: Double?
    public let nowLabel: String
    /// Where the auction stands that the order waits for: it works then, and in no session (A88).
    public var auctionPosition: Double?

    /// The same bar with the piece at `index` wider by `share` of the whole, half of it from each neighbour. What stands on the bar, its
    /// ticks, now and the auction, moves along, so that each stays at its time (A152).
    public func widened(_ index: Int, by share: Double) -> TicketCoverageBar {
        guard share > 0, segments.indices.contains(index - 1), segments.indices.contains(index + 1) else { return self }
        let marks = [segments[index - 1].from, segments[index].from, segments[index].to, segments[index + 1].to]
        let places = [marks[0], marks[1] - share / 2, marks[2] + share / 2, marks[3]]
        guard zip(marks, marks.dropFirst()).allSatisfy({ $0 < $1 }), zip(places, places.dropFirst()).allSatisfy({ $0 < $1 }) else { return self }
        func place(_ time: Double) -> Double {
            guard let part = (0..<3).first(where: { marks[$0] <= time && time <= marks[$0 + 1] }) else { return time }
            return places[part] + (time - marks[part]) / (marks[part + 1] - marks[part]) * (places[part + 1] - places[part])
        }
        return TicketCoverageBar(
            segments: segments.map {
                Segment(
                    kind: $0.kind, title: $0.title, shortTitle: $0.shortTitle, from: place($0.from), to: place($0.to), isCovered: $0.isCovered, help: $0.help
                )
            },
            ticks: ticks.map { $0.standing(at: place($0.position)) },
            nowPosition: nowPosition.map(place), nowLabel: nowLabel, auctionPosition: auctionPosition.map(place)
        )
    }
}

public struct TicketHoursRow: Sendable, Hashable, Codable, Identifiable {
    public let id: TradingHoursChoice
    public let title: String
    /// The option's hours, or the reason under the row. Two neighbours with one reason show it once.
    public let detail: String
    public let isSelected: Bool
    public let disabledReason: String?
    public let help: String
    public let bar: TicketCoverageBar

    public var isEnabled: Bool { disabledReason == nil }
}

public struct TicketHoursSection: Sendable, Hashable, Codable {
    public let title: String
    /// `"Trade date Fri, Dec 4"`.
    public let tradeDateText: String
    /// `"Fri, Dec 4"`, for a column with too little room for the whole text.
    public let shortTradeDateText: String
    /// `"Closes early"` beside a day that ends before the usual time.
    public let closesEarlyText: String?
    public let rows: [TicketHoursRow]
    /// The large bar of the chosen hours; nil for options.
    public let bar: TicketCoverageBar?
    /// `"Working now. Ends 4:00 PM ET."`
    public let status: String
    public let notices: [TicketNotice]
}

/// What IBKR said about the symbol typed into the condition editor (`A88`). An answer about an earlier text says nothing about this one.
public struct TicketSymbolLookup: Sendable, Hashable {
    public enum Answer: Sendable, Hashable {
        case waiting
        /// IBKR knows no such symbol.
        case unknown
        /// It could not be asked, or did not answer; in one sentence.
        case refused(String)
    }

    public let symbol: String
    public let answer: Answer

    public init(symbol: String, answer: Answer) {
        self.symbol = symbol
        self.answer = answer
    }
}

public struct TicketConditionEditor: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case sendOnlyWhen
        case cancelIf
    }

    public var kind: Kind
    public var symbolText: String
    public var `operator`: OrderConditionOperator
    public var priceText: String
    /// Whether a price has stood there: an empty field is asked for only then.
    var hadPrice: Bool?
    /// The price belongs to the symbol before: the last price of this one takes its place as soon as it is known.
    var awaitsPrice: Bool?
}

public struct TicketConditionEditorSection: Sendable, Hashable, Codable {
    public let kinds: [TicketOption]
    public let operators: [TicketOption]
    public let symbolText: String
    public let priceText: String
    /// `"Last 612.40"`, or what is wrong.
    public let note: TicketNotice
    /// Why the condition cannot be taken yet.
    public let commitReason: String?
}

public struct TicketMoreSection: Sendable, Hashable, Codable {
    /// `"More from IB (2 set, 1 does not fit)"`.
    public let header: String
    public let isOpen: Bool
    public let adaptiveIsOn: Bool
    public let adaptiveReason: String?
    public let priorities: [TicketOption]
    /// `"Send only when SPY is above 615.00"`, or that there is no condition.
    public let conditionText: String
    public let conditionNote: String
    public let conditionReason: String?
    public let hasCondition: Bool
    public let editor: TicketConditionEditorSection?
    public let goodAfter: TicketFieldState
    public let displaySize: TicketFieldState
    public let adjustment: [TicketFieldState]
    public let adjustmentNote: String
    /// How IBKR triggers this order: it is IBKR's default and not a choice in Keel.
    public let triggerText: String?
}

/// One figure of the `If it fills` row, or one changed value of a working order.
public struct TicketImpactCell: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let value: String
    public let detail: String
    public let tone: TradingTone
    /// The value is known in the review only.
    public var isLater = false
}

public struct OrderChangeRow: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let before: String
    public let after: String
}

public struct TicketFooterSection: Sendable, Hashable, Codable {
    public let title: String
    public let cells: [TicketImpactCell]
    public let changes: [OrderChangeRow]
    /// Shown in place of `changes` while a working order has none.
    public let emptyText: String
    public let sentence: String
    public let notices: [TicketNotice]
    public let reviewTitle: String
    public let reviewDisabledReason: String?
    /// The reason stands at its field in full, with the button that helps: the foot does not say it again (`REH-O15`).
    public var isReasonAtField = false
    /// Nothing for a working order: its change is discarded instead.
    public let clearTitle: String?
    /// `Discard Change` for a working order; the window itself is left by the round button of its head or by Esc.
    public let discardTitle: String?
}

public struct TicketOptionQuoteSection: Sendable, Hashable, Codable {
    public let rows: [TicketImpactCell]
    public let note: String
}

// MARK: - Chart

/// Lines of the draft on the chart. The raw value is the line's identity while it is dragged.
public enum TicketChartLineId: String, Sendable, Hashable, Codable, CaseIterable {
    case entry, trigger, limit, trailing, priceCap, marker, bracketStop, bracketTarget
}

public struct TicketChartLine: Sendable, Hashable, Codable, Identifiable {
    public let id: TicketChartLineId
    public let price: Double
    public let label: String
    public let side: OrderSide
    public let isDraggable: Bool
    public let help: String

    /// The same line as a price level for `LevelSpreader`.
    public var priceLevel: ChartPriceLevel {
        ChartPriceLevel(id: "draft.\(id.rawValue)", price: price, label: label, kind: .draft, isDraggable: isDraggable)
    }
}

public struct TicketChartZone: Sendable, Hashable, Codable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case loss, gain, trail
    }

    public let kind: Kind
    public let lowPrice: Double
    public let highPrice: Double
    public let label: String
}

public struct TicketChartSection: Sendable, Hashable, Codable {
    public let lines: [TicketChartLine]
    public let zones: [TicketChartZone]
    /// `"No price line: it takes the auction price."`
    public let cornerNote: String?

    public func line(_ id: TicketChartLineId) -> TicketChartLine? {
        lines.first { $0.id == id }
    }
}
