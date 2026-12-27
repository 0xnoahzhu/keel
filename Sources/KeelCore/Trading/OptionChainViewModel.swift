import Foundation
import KeelDomain
import KeelStorage

// The option chain: calls left, puts right, strikes between them (`FEATURE-SPEC.md` §6, `options.js`).

// MARK: - Input

/// What the option chain and the strategy builder are worked out from.
public struct OptionChainEnvironment: Sendable, Hashable {
    /// The stock, ETF or index whose options are shown.
    public var underlying: Contract
    public var quote: Quote?
    public var expirations: [OptionExpirationSpec]
    /// The chains received so far, by expiry id.
    public var chains: [String: OptionChainSnapshot]
    public var positions: [Position]
    public var workingOrders: [Order]
    /// Nil until IB has sent the account.
    public var account: AccountFigures?
    public var gate: TradeActionGate
    public var isReplaying: Bool
    /// The connection is lost: quotes and the chain stand still since then.
    public var frozenSince: Date?
    /// IB Gateway is there, and its own connection to IBKR is not (`A107`).
    public var areServersAway = false
    /// Why IBKR gives no price of the underlying, in the user's language.
    public var priceRefusal: String?
    /// The last daily close: without a price of now the chain opens there.
    public var lastClose: Double?
    /// Options traded today and on an average day (generic ticks 100 and 105).
    public var optionVolumeToday: Int?
    public var optionVolumeAverage: Int?
    /// IB has not listed the expiries yet: nothing says that there are none.
    public var isWaitingForExpirations = false
    /// Why IB gives no expiries, or no chain for an expiry, in the user's language.
    public var expirationsRefusal: String?
    public var chainRefusals: [String: String] = [:]
    /// How many of the options in sight have a line; `nil` while none is in sight.
    public var strikeLines: StrikeLines?
    /// `schedule` is that of a contract IBKR has named, and not what most options keep to (`A113`).
    public var areHoursNamed = false
    /// The history that ranks the volatility is there. Without it there is no rank.
    public var isVolatilityRanked = true
    /// Why there is no history to rank it by, in one sentence.
    public var volatilityRefusal: String?
    /// The price steps that IBKR has named, by `Contract.id`: for an order of a single leg.
    public var priceRules: [String: PriceIncrementRule] = [:]
    /// The estimated day of the next earnings, which may come after the expiries (`A92`).
    public var earnings: EarningsEstimate?
    public var serverVersion: Int?
    public var schedule: SessionSchedule
    public var now: Date
    public var settings: KeelSettings
    public var localizer: Localizer

    public init(
        underlying: Contract,
        quote: Quote? = nil,
        expirations: [OptionExpirationSpec] = [],
        chains: [String: OptionChainSnapshot] = [:],
        positions: [Position] = [],
        workingOrders: [Order] = [],
        account: AccountFigures?,
        gate: TradeActionGate = .allowed,
        isReplaying: Bool = false,
        frozenSince: Date? = nil,
        optionVolumeToday: Int? = nil,
        optionVolumeAverage: Int? = nil,
        serverVersion: Int? = nil,
        schedule: SessionSchedule = .usOptions,
        now: Date,
        settings: KeelSettings = KeelSettings(),
        localizer: Localizer = .english
    ) {
        self.underlying = underlying
        self.quote = quote
        self.expirations = expirations
        self.chains = chains
        self.positions = positions
        self.workingOrders = workingOrders
        self.account = account
        self.gate = gate
        self.isReplaying = isReplaying
        self.frozenSince = frozenSince
        self.optionVolumeToday = optionVolumeToday
        self.optionVolumeAverage = optionVolumeAverage
        self.serverVersion = serverVersion
        self.schedule = schedule
        self.now = now
        self.settings = settings
        self.localizer = localizer
    }

    /// The expiries whose expected move comes from the volatility for 30 days, because their own options have not given one:
    /// those nobody has opened yet, and those IBKR has no figure for (`A93`).
    public var expiriesOnThirtyDays: Set<String> = []

    var phrases: TradingPhrases { TradingPhrases(localizer: localizer, now: now) }

    /// Shares of the underlying in the account.
    var heldShares: Int {
        positions.filter { $0.contract.holdingKey == underlying.holdingKey }.reduce(Decimal.zero) { $0 + $1.quantity }.wholeShares
    }

    /// Those of them that no other call needs (`StrategyCalculator.freeShares`).
    func freeShares(for strategy: [StrategyLeg] = []) -> Int {
        StrategyCalculator.freeShares(
            of: underlying.symbol, positions: positions, workingOrders: workingOrders, strategy: strategy
        )
    }

    func held(_ contract: Contract) -> Int {
        positions.first { $0.contract.holdingKey == contract.holdingKey }?.quantity.wholeShares ?? 0
    }

    /// The first API version whose preview takes combinations: IB Gateway 10.53.
    static let combinationPreviewServerVersion = 228

    var canPreviewCombinations: Bool {
        (serverVersion ?? 0) >= Self.combinationPreviewServerVersion
    }
}

// MARK: - Pieces

public struct OptionChainHeader: Sendable, Hashable {
    public let symbol: String
    public let name: String
    public let lastText: String
    public let changeText: String
    public let changeTone: TradingTone
    /// `IV 48.8%`, of the options at the money.
    public let impliedVolatilityText: String?
    /// `HV 42.1%`, how much the price really moved.
    public let historicalVolatilityText: String?
    /// 0 to 100, for the bar beside the word.
    public let impliedVolatilityRank: Int?
    public let rankText: String?
    public let expectedMoveText: String?
    public let volumeText: String?
    public let greeksText: String
    /// Frozen, delayed or today's chain during a replay.
    public let notices: [TicketNotice]
    public let buyTitle: String
    public let sellTitle: String
    public let tradeDisabledReason: String?
    /// What the figures mean, for the pointer and for VoiceOver.
    public let impliedVolatilityHelp: String
    public let rankHelp: String
    public let expectedMoveHelp: String?
    public let volumeHelp: String?
    public let greeksHelp: String
    /// The figure inside each text; the words around it are written in grey.
    public let impliedVolatilityValue: String?
    public let historicalVolatilityValue: String?
    public let expectedMoveValue: String?
    /// What a notice means, by its text.
    public let noticeHelps: [String: String]
}

public struct OptionExpiryChip: Sendable, Hashable, Identifiable {
    public let id: String
    public let title: String
    public let daysText: String
    public let moveText: String
    public let kindText: String
    /// The company reports before this expiry.
    public let hasEarnings: Bool
    public let isSelected: Bool
    public let help: String
    public let earningsHelp: String?
}

/// Shared horizontal geometry for the option expiry strip and its earlier/later arrows (`A159`).
/// Both `OptionChainViewModel` and `OptionExpiryStripView` read from here so arrow deductions never diverge.
public enum OptionExpiryStripMetrics {
    public static let edgePadding: Double = 12
    public static let arrowGap: Double = 6
    public static let barInset: Double = 2
    public static let standardArrowSize: Double = 28
    public static let mediumArrowSize: Double = 24
    public static let compactArrowSize: Double = 20
    public static let minimumHitSize: Double = 28

    /// Distance from the strip edge to the first chip (or from the last chip to the trailing edge) when arrows of `arrowSize` are shown.
    public static func leadingChipInset(arrowSize: Double) -> Double {
        edgePadding + arrowSize + arrowGap + barInset
    }

    /// Total horizontal width deducted for both earlier/later arrows, edge padding, gaps, and capsule insets.
    public static func arrowDeduction(arrowSize: Double) -> Double {
        2 * leadingChipInset(arrowSize: arrowSize)
    }
}

/// The chips that fit the width, and whether the arrows beside them lead on.
public struct OptionExpiryStrip: Sendable, Hashable {
    public let chips: [OptionExpiryChip]
    public let canGoBack: Bool
    public let canGoOn: Bool
    /// False when a narrow pane drops days to fit two expiries instead of one (`A159`).
    public let showsDays: Bool
    /// Visual diameter of the earlier/later round buttons (`28`, `24`, or `20`; `A159`).
    public let arrowSize: Double

    public init(
        chips: [OptionExpiryChip],
        canGoBack: Bool,
        canGoOn: Bool,
        showsDays: Bool = true,
        arrowSize: Double = OptionExpiryStripMetrics.standardArrowSize
    ) {
        self.chips = chips
        self.canGoBack = canGoBack
        self.canGoOn = canGoOn
        self.showsDays = showsDays
        self.arrowSize = arrowSize
    }
}

public struct OptionColumnHead: Sendable, Hashable, Identifiable {
    public let id: OptionChainColumn
    public let title: String
    /// What the figures of the column are.
    public let help: String
}

public struct OptionColumnChoice: Sendable, Hashable, Identifiable {
    public let id: OptionChainColumn
    public let title: String
    public let isChosen: Bool
    /// Bid and Ask are always shown.
    public let lockedReason: String?
}

public struct OptionCell: Sendable, Hashable, Identifiable {
    public let id: OptionChainColumn
    public let text: String
    /// `+1` or `−1` while the contract is a leg of the strategy.
    public let legText: String?
    public let legHelp: String?
    public let isInTheMoney: Bool
    /// The keyboard is here.
    public let isCursor: Bool
    /// What a click does, or why a figure is missing.
    public let help: String?
    /// A click on Ask buys one contract into the strategy, a click on Bid sells one.
    public let legSide: OrderSide?
    /// Nothing keeps the figure up to date: it is drawn paler, and `help` says from when it is.
    public var isStanding = false
}

public struct OptionStrikeTag: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case heldCall, heldPut, working, adjusted
    }

    public let id: Kind
    public let text: String
    public let help: String
}

public struct OptionStrikeRow: Sendable, Hashable, Identifiable {
    /// The strike price; for an adjusted contract beside the standard ones its `place` (`OptionChainRow`).
    public let id: Double
    public let strikeText: String
    public let tags: [OptionStrikeTag]
    public let isAtTheMoney: Bool
    public let isInsideExpectedMove: Bool
    /// The dashed lines of the expected move run above the first and below the last strike inside it.
    public let isFirstInside: Bool
    public let isLastInside: Bool
    public let help: String?
    /// From the outside in: Bid and Ask stand beside the strike.
    public let calls: [OptionCell]
    public let puts: [OptionCell]
    /// Whether the expiry has this strike is not known yet: the row is pale and cannot be used (`A113`).
    public var isBeingLookedUp = false
}

/// The line of the current price, with the shares of the strategy.
public struct OptionSpotRow: Sendable, Hashable {
    public let priceText: String
    public let buyTitle: String
    public let sellTitle: String
    /// `+100 sh` while shares are a leg.
    public let legText: String?
    /// Since when and why the price stands still; `nil` for a live one.
    public var standingHelp: String?
}

public enum OptionChainRowItem: Sendable, Hashable {
    case strike(OptionStrikeRow)
    case spot(OptionSpotRow)
}

/// Where the keyboard stands in the chain.
public struct OptionChainCursor: Sendable, Hashable {
    public enum Cell: Int, Sendable, Hashable, CaseIterable {
        case callBid, callAsk, putBid, putAsk

        public var right: OptionRight { self == .callBid || self == .callAsk ? .call : .put }
        public var side: OrderSide { self == .callAsk || self == .putAsk ? .buy : .sell }
    }

    public var strike: Double
    public var cell: Cell
}

/// What the page has to do; everything else the view model does itself.
public enum OptionChainAction: Sendable, Hashable {
    /// One contract, or the shares, in the order window.
    case openTicket(Contract, side: OrderSide)
    case addAlert(Contract)
    case reviewExercise(Contract)
    case openChain(symbol: String)
}

public struct OptionContractMenuItem: Sendable, Hashable, Identifiable {
    public enum Command: Sendable, Hashable {
        case perform(OptionChainAction)
        case addLeg(OrderSide)
        case removeLeg
    }

    public let id: String
    public let title: String
    public let command: Command
    public let disabledReason: String?
    public let startsSection: Bool

    public var isEnabled: Bool { disabledReason == nil }
}

// MARK: - Option Chain

public struct OptionChainViewModel: Sendable, Hashable {
    public enum Phase: Sendable, Hashable {
        /// Calls, puts and strikes are there.
        case chain
        case loading(text: String)
        /// The symbol has no options.
        case unavailable(text: String)
        /// An index: its ETF has the options.
        case index(text: String, buttonTitle: String, symbol: String)
    }

    public private(set) var environment: OptionChainEnvironment
    public private(set) var expiryId: String?
    public private(set) var chosenColumns: [OptionChainColumn]
    public private(set) var cursor: OptionChainCursor?
    public private(set) var isFocused = false
    private var firstVisibleExpiry = 0
    /// The contract the page was asked to open at, until the expiries have arrived.
    private var requested: PeekOptionChainCursorFocus?
    /// The contract the preview adds to the strategy, until its chain has arrived.
    private var legToAdd: PeekOptionChainCursorFocus?
    /// The adjusted contract the cursor goes to as soon as its row is there: its strike alone names the standard one.
    private var adjustedToFind: PeekOptionChainCursorFocus?
    /// Every symbol keeps its expiry and its strategy while the page shows another one.
    private var kept: [String: Kept] = [:]
    /// The strategy beside the chain. Its legs are marked in the chain.
    public var builder: StrategyBuilderViewModel

    private struct Kept: Sendable, Hashable {
        var expiryId: String?
        var strategy: StrategyDraft
    }

    public init(
        environment: OptionChainEnvironment,
        expiryId: String? = nil,
        columns: [OptionChainColumn] = OptionChainColumn.defaultColumns
    ) {
        self.environment = environment
        let known = environment.expirations
        // The first expiry with some days left: today's options are for those who look for them.
        let start = known.first { $0.id == expiryId } ?? known.first { $0.dte >= 5 } ?? known.first
        self.expiryId = start?.id ?? expiryId
        self.chosenColumns = Self.ordered(columns)
        self.builder = StrategyBuilderViewModel(environment: environment, expiryId: start?.id ?? expiryId)
    }

    /// Takes new quotes, chains, positions and orders. The expiry, the columns and the strategy stay.
    public mutating func receive(_ newEnvironment: OptionChainEnvironment) {
        guard newEnvironment.underlying.id == environment.underlying.id else {
            var kept = kept
            kept[environment.underlying.id] = Kept(expiryId: expiryId, strategy: builder.draft)
            let returning = kept.removeValue(forKey: newEnvironment.underlying.id)
            let hadFocus = isFocused
            self = OptionChainViewModel(environment: newEnvironment, expiryId: returning?.expiryId, columns: chosenColumns)
            self.kept = kept
            isFocused = hadFocus
            if let strategy = returning?.strategy { builder.restore(strategy) }
            return
        }
        environment = newEnvironment
        openRequested()
        if expiry == nil {
            expiryId = (newEnvironment.expirations.first { $0.dte >= 5 } ?? newEnvironment.expirations.first)?.id
        }
        builder.receive(newEnvironment, expiryId: expiryId)
        findAdjusted()
        addRequestedLeg()
    }

    public var phase: Phase {
        guard environment.underlying.isTradable else {
            let proxy = environment.underlying.proxyETFSymbol ?? "SPY"
            return .index(
                text: t("options.index.text", environment.underlying.symbol),
                buttonTitle: t("options.index.open", proxy),
                symbol: proxy
            )
        }
        if chain != nil { return .chain }
        if let refusal = environment.expirationsRefusal ?? expiryId.flatMap({ environment.chainRefusals[$0] }) {
            return .unavailable(text: refusal)
        }
        guard !environment.expirations.isEmpty || expiryId != nil || environment.isWaitingForExpirations else {
            return .unavailable(text: t("palette.symbol.noOptions", environment.underlying.symbol))
        }
        return .loading(text: t("options.loading"))
    }

    /// Whether the row of expiries can be used: also while the strikes of the chosen one are on their way or were refused.
    public var showsExpiries: Bool {
        switch phase {
        case .chain: true
        case .loading, .unavailable: !environment.expirations.isEmpty
        case .index: false
        }
    }

    /// Only the strikes are missing: everything around them stays.
    public var isWaitingForStrikes: Bool {
        if case .loading = phase { showsExpiries } else { false }
    }

    public var expiry: OptionExpirationSpec? { environment.expirations.first { $0.id == expiryId } }
    public var snapshot: OptionChainSnapshot? { expiryId.flatMap { environment.chains[$0] } }
    var chain: OptionChain? { snapshot?.chain }

    /// The expiry whose chain is still missing, for the page to ask IBKR for.
    public var missingExpiryId: String? { chain == nil && environment.underlying.isTradable ? expiryId : nil }

    var phrases: TradingPhrases { environment.phrases }

    func t(_ key: String, _ arguments: String...) -> String {
        environment.localizer.format(key, arguments: arguments)
    }
}

// MARK: - Expiries and Columns

extension OptionChainViewModel {
    @discardableResult
    public mutating func chooseExpiry(_ id: String) -> Bool {
        guard id != expiryId, environment.expirations.contains(where: { $0.id == id }) else { return false }
        expiryId = id
        builder.receive(environment, expiryId: id)
        return true
    }

    /// ← and →: the expiry before or after. False at either end.
    @discardableResult
    public mutating func stepExpiry(by step: Int) -> Bool {
        let all = environment.expirations
        guard let index = all.firstIndex(where: { $0.id == expiryId }) else { return false }
        return chooseExpiry(all[min(max(index + step, 0), all.count - 1)].id)
    }

    /// Opens the chain at one contract: its expiry, the cursor on its row.
    public mutating func open(at place: PeekOptionChainCursorFocus) {
        requested = place
        openRequested()
        findAdjusted()
        addRequestedLeg()
    }

    private mutating func openRequested() {
        guard let place = requested, place.underlyingSymbol == environment.underlying.symbol, !environment.expirations.isEmpty else { return }
        requested = nil
        guard place.expiryCode == expiryId || chooseExpiry(place.expiryCode) else { return }
        cursor = OptionChainCursor(strike: place.strike, cell: Self.cell(right: place.right, side: place.focusAskSide ? .buy : .sell))
        legToAdd = place.addsLeg ? place : nil
        adjustedToFind = Contract.isAdjustedClass(place.tradingClass, of: place.underlyingSymbol) ? place : nil
    }

    private mutating func findAdjusted() {
        guard let place = adjustedToFind, let chain else { return }
        // An adjusted contract is never added, and least of all the standard one of its strike in its place.
        if legToAdd == place { legToAdd = nil }
        guard place.expiryCode == expiryId else {
            adjustedToFind = nil
            return
        }
        let row = chain.rows.first {
            abs($0.strike - place.strike) < 1e-6 && $0.contract(place.right)?.option?.tradingClass == place.tradingClass
        }
        // It can still be among those that are being looked up.
        guard row != nil || !chain.isBeingLookedUp else { return }
        adjustedToFind = nil
        if let row { cursor?.strike = row.place }
    }

    /// `Add to Strategy` of the preview: one contract, long, as after a click on its ask. Another expiry chosen meanwhile gives it up.
    private mutating func addRequestedLeg() {
        guard let place = legToAdd, let chain, chain.row(at: place.strike)?.isBeingLookedUp != true else { return }
        legToAdd = nil
        guard place.expiryCode == expiryId else { return }
        clickCell(strike: place.strike, right: place.right, side: .buy)
    }

    public static let chipWidth = 140.0
    public static let compactChipWidth = 116.0

    private func visibleStripLayout(
        width: Double,
        chipWidth: Double = Self.chipWidth,
        compactChipWidth: Double? = nil
    ) -> (range: Range<Int>, showsDays: Bool, arrowSize: Double) {
        let count = environment.expirations.count
        let fullW = max(1, chipWidth)
        let compactW = max(1, compactChipWidth ?? min(chipWidth, Self.compactChipWidth))
        let room28 = width - OptionExpiryStripMetrics.arrowDeduction(arrowSize: OptionExpiryStripMetrics.standardArrowSize)
        let room24 = width - OptionExpiryStripMetrics.arrowDeduction(arrowSize: OptionExpiryStripMetrics.mediumArrowSize)
        let room20 = width - OptionExpiryStripMetrics.arrowDeduction(arrowSize: OptionExpiryStripMetrics.compactArrowSize)

        let withDays28 = min(count, max(0, Int((room28 / fullW).rounded(.down))))
        let withDays24 = min(count, max(0, Int((room24 / fullW).rounded(.down))))

        let fitting: Int
        let showsDays: Bool
        let arrowSize: Double
        if withDays28 >= 2 && withDays28 >= withDays24 {
            // Arrows 28 and expiries with days.
            fitting = withDays28
            showsDays = true
            arrowSize = OptionExpiryStripMetrics.standardArrowSize
        } else if withDays24 > withDays28 && (withDays24 >= 3 || (withDays24 == count && withDays24 >= 2)) {
            // Keep every expiry visible with 24-pt arrows so no expiry is lost when arrows grow to 28.
            fitting = withDays24
            showsDays = true
            arrowSize = OptionExpiryStripMetrics.mediumArrowSize
        } else if count >= 2, room28 >= 2 * compactW {
            // Arrows 28 and two expiries without days.
            fitting = 2
            showsDays = false
            arrowSize = OptionExpiryStripMetrics.standardArrowSize
        } else if count >= 2, room24 >= 2 * compactW {
            // Arrows give way to 24 so two expiries without days still fit.
            fitting = 2
            showsDays = false
            arrowSize = OptionExpiryStripMetrics.mediumArrowSize
        } else if count >= 2, room20 >= 2 * compactW {
            // Arrows give way to 20 so two expiries without days still fit.
            fitting = 2
            showsDays = false
            arrowSize = OptionExpiryStripMetrics.compactArrowSize
        } else {
            // One expiry with days, and arrows 28 again when they fit.
            fitting = 1
            showsDays = true
            if room28 >= fullW {
                arrowSize = OptionExpiryStripMetrics.standardArrowSize
            } else if room24 >= fullW {
                arrowSize = OptionExpiryStripMetrics.mediumArrowSize
            } else {
                arrowSize = OptionExpiryStripMetrics.compactArrowSize
            }
        }
        guard count > fitting else { return (0..<count, showsDays, OptionExpiryStripMetrics.standardArrowSize) }
        let start = min(max(firstVisibleExpiry, 0), count - fitting)
        return (start..<(start + fitting), showsDays, arrowSize)
    }

    private func visibleRange(
        width: Double,
        chipWidth: Double = Self.chipWidth,
        compactChipWidth: Double? = nil
    ) -> Range<Int> {
        visibleStripLayout(width: width, chipWidth: chipWidth, compactChipWidth: compactChipWidth).range
    }

    /// Brings the chosen expiry into the row of chips after a key moved it.
    public mutating func revealExpiry(width: Double, chipWidth: Double = Self.chipWidth, compactChipWidth: Double? = nil) {
        guard let index = environment.expirations.firstIndex(where: { $0.id == expiryId }) else { return }
        let range = visibleRange(width: width, chipWidth: chipWidth, compactChipWidth: compactChipWidth)
        if index < range.lowerBound { firstVisibleExpiry = index }
        if index >= range.upperBound { firstVisibleExpiry = index - range.count + 1 }
    }

    /// The arrows beside the chips.
    public mutating func scrollExpiries(by step: Int, width: Double, chipWidth: Double = Self.chipWidth, compactChipWidth: Double? = nil) {
        let range = visibleRange(width: width, chipWidth: chipWidth, compactChipWidth: compactChipWidth)
        firstVisibleExpiry = min(max(range.lowerBound + step, 0), environment.expirations.count - range.count)
    }

    /// Every expiration formatted as a chip, so the strip can measure the equal width all chips need before paging (`A158`).
    public func allExpiryChips() -> [OptionExpiryChip] {
        let phrases = phrases
        return environment.expirations.map { chip(for: $0, phrases: phrases) }
    }

    public func expiryStrip(width: Double, chipWidth: Double = Self.chipWidth, compactChipWidth: Double? = nil) -> OptionExpiryStrip {
        let layout = visibleStripLayout(width: width, chipWidth: chipWidth, compactChipWidth: compactChipWidth)
        let range = layout.range
        let phrases = phrases
        let chips = environment.expirations[range].map { chip(for: $0, phrases: phrases) }
        return OptionExpiryStrip(
            chips: chips,
            canGoBack: range.lowerBound > 0,
            canGoOn: range.upperBound < environment.expirations.count,
            showsDays: layout.showsDays,
            arrowSize: layout.arrowSize
        )
    }

    private func chip(for spec: OptionExpirationSpec, phrases: TradingPhrases) -> OptionExpiryChip {
        let isKnown = spec.expectedMove > 0
        let hasEarnings = spec.spansEarnings || environment.earnings?.fallsBefore(spec.tradeDate) == true
        let move = isKnown ? "\u{00B1}\(KeelFormat.decimal(spec.expectedMove))" : KeelFormat.emDash
        let helpBase: String
        if environment.localizer.clock.isDefault {
            helpBase = t(
                "options.expiry.help",
                phrases.longDay(spec.tradeDate),
                daysLeft(spec),
                isKnown ? "\u{00B1}$\(KeelFormat.decimal(spec.expectedMove))" : KeelFormat.emDash,
                isKnown ? "\u{00B1}\(KeelFormat.decimal(spec.expectedMovePercent, decimals: 1))%" : KeelFormat.emDash,
                KeelFormat.timeOfDay(minute: spec.lastTradeMinuteET)
            )
        } else {
            let lastTrade = environment.localizer.formattedTimeWithZone(
                easternCalendarDate: spec.tradeDate,
                minuteET: spec.lastTradeMinuteET
            )
            helpBase = t(
                "time.options.expiry.help",
                phrases.longDay(spec.tradeDate),
                daysLeft(spec),
                isKnown ? "\u{00B1}$\(KeelFormat.decimal(spec.expectedMove))" : KeelFormat.emDash,
                isKnown ? "\u{00B1}\(KeelFormat.decimal(spec.expectedMovePercent, decimals: 1))%" : KeelFormat.emDash,
                lastTrade
            )
        }
        return OptionExpiryChip(
            id: spec.id,
            title: phrases.expiryDay(spec.tradeDate, daysLeft: spec.dte),
            daysText: spec.dte == 0 ? t("options.expiry.today") : t("options.expiry.days", String(spec.dte)),
            moveText: move,
            kindText: t("options.expiry.\(spec.kind.rawValue)"),
            hasEarnings: hasEarnings,
            isSelected: spec.id == expiryId,
            help: helpBase + (isKnown && environment.expiriesOnThirtyDays.contains(spec.id) ? "\n" + t("options.help.thirtyDays") : ""),
            earningsHelp: hasEarnings ? t("options.expiry.earnings") : nil
        )
    }

    /// Its day is "expires today" only until its options stop.
    private func daysLeft(_ expiry: OptionExpirationSpec) -> String {
        OptionExpiryTime.secondsLeft(until: expiry.tradeDate, at: environment.now) > 0 ? phrases.daysLeft(expiry.dte) : t("options.expiry.expired")
    }

    /// `"Fri, Dec 11 · 7 days left · Last trade 4:00 PM ET"`.
    public var expiryLine: String? {
        expiry.map {
            let lastTradeText = environment.localizer.clock.isDefault
                ? t("options.expiry.lastTrade", KeelFormat.timeOfDay(minute: $0.lastTradeMinuteET))
                : t("time.options.expiry.lastTrade", environment.localizer.formattedTimeWithZone(easternCalendarDate: $0.tradeDate, minuteET: $0.lastTradeMinuteET))
            return [
                phrases.longDay($0.tradeDate),
                $0.dte <= 0 ? daysLeft($0)
                    : $0.dte == 1 ? t("options.expiry.oneDay") : t("options.expiry.dayCount", String($0.dte)),
                lastTradeText
            ].joined(separator: " \u{00B7} ")
        }
    }

    // MARK: Columns

    static func ordered(_ columns: [OptionChainColumn]) -> [OptionChainColumn] {
        OptionChainColumn.allCases.filter { $0.isAlwaysVisible || columns.contains($0) }
    }

    public var columnChoices: [OptionColumnChoice] {
        OptionChainColumn.allCases.map { column in
            OptionColumnChoice(
                id: column,
                title: t("options.column.\(column.rawValue)"),
                isChosen: chosenColumns.contains(column),
                lockedReason: column.isAlwaysVisible ? t("options.columns.fixed") : nil
            )
        }
    }

    /// The columns that were chosen before, also before a restart.
    public mutating func chooseColumns(_ columns: [OptionChainColumn]) {
        chosenColumns = Self.ordered(columns)
    }

    @discardableResult
    public mutating func toggleColumn(_ column: OptionChainColumn) -> Bool {
        guard !column.isAlwaysVisible else { return false }
        chosenColumns = Self.ordered(
            chosenColumns.contains(column) ? chosenColumns.filter { $0 != column } : chosenColumns + [column]
        )
        return true
    }

    /// The columns of one side that fit, Bid and Ask first.
    public func visibleColumns(width: Double) -> [OptionChainColumn] {
        OptionChain.fittingColumns(chosen: chosenColumns, availableWidth: width)
    }

    /// Said in the column chooser when the width leaves some of them out.
    public func droppedColumnsText(width: Double) -> String? {
        let shown = visibleColumns(width: width)
        let missing = chosenColumns.filter { !shown.contains($0) }
        guard !missing.isEmpty else { return nil }
        return t("options.columns.noRoom", environment.localizer.list(missing.map { t("options.column.\($0.rawValue)") }))
    }

    /// Calls mirror the puts: their outer columns stand on the left, Bid and Ask beside the strike.
    private static func callOrder(_ columns: [OptionChainColumn]) -> [OptionChainColumn] {
        Array(columns.dropFirst(2).reversed()) + Array(columns.prefix(2))
    }

    public func columnHeads(width: Double) -> (calls: [OptionColumnHead], strike: String, puts: [OptionColumnHead]) {
        let columns = visibleColumns(width: width)
        func heads(_ columns: [OptionChainColumn]) -> [OptionColumnHead] {
            columns.map { OptionColumnHead(id: $0, title: t("options.column.\($0.rawValue)"), help: t("options.column.help.\($0.rawValue)")) }
        }
        return (heads(Self.callOrder(columns)), t("options.column.strike"), heads(columns))
    }
}

// MARK: - Header and Rows

extension OptionChainViewModel {
    public var header: OptionChainHeader {
        let quote = environment.quote
        let underlying = environment.underlying
        let change = quote?.change
        var notices: [TicketNotice] = []
        var noticeHelps: [String: String] = [:]
        // First of all, and so the last to lose its room (A122).
        if environment.frozenSince == nil, !environment.isReplaying, quote?.isHaltedNow == true {
            notices.append(TicketNotice(t("trade.halted"), isRefusal: true))
            noticeHelps[t("trade.halted")] = environment.localizer.haltedHelp(underlying.symbol)
        }
        if let since = environment.frozenSince {
            let time = environment.localizer.standingTime(since, now: environment.now)
            let text = environment.localizer.frozenSince(since, now: environment.now)
            notices.append(TicketNotice(text, isRefusal: false))
            noticeHelps[text] = t(environment.areServersAway ? "options.help.serversAway" : "options.help.frozen", time)
        } else if let standing = environment.standing {
            let text = environment.localizer.standingMark(standing, now: environment.now)
            notices.append(TicketNotice(text, isRefusal: false))
            noticeHelps[text] = environment.localizer.standingHelp(standing, now: environment.now)
        }
        let hasDelayedRows = chain?.rows.contains { $0.call.isDelayed || $0.put.isDelayed } == true
        if quote?.feedKind.isDelayed == true || snapshot?.feedKind.isDelayed == true || hasDelayedRows {
            notices.append(TicketNotice(t("phrase.delayed"), isRefusal: false))
            noticeHelps[t("phrase.delayed")] = t("options.help.delayed")
        }
        if !environment.isReplaying, environment.frozenSince == nil, areOptionsClosed {
            notices.append(TicketNotice(t("strip.closedTag"), isRefusal: false))
            noticeHelps[t("strip.closedTag")] = t("options.closed.help")
        }
        if let lines = environment.strikeLines, lines.live == 0, let refusal = lines.refusal, !environment.isReplaying, environment.frozenSince == nil {
            let text = environment.localizer.words(.refused(refusal))
            notices.append(TicketNotice(text, isRefusal: false))
            noticeHelps[text] = environment.localizer.sentence(.refused(refusal), now: environment.now)
        }
        // Where nothing moves the words would only be wrong: the marks beside them say why.
        if let lines = environment.strikeLines, lines.live > 0, lines.live < lines.wanted, !environment.isReplaying, environment.frozenSince == nil,
           environment.standing == nil, !areOptionsClosed {
            let text = t("options.lines", String(lines.live), String(lines.wanted))
            notices.append(TicketNotice(text, isRefusal: false))
            noticeHelps[text] = t("options.lines.help", String(lines.ceiling))
        }
        if environment.isReplaying { notices.append(TicketNotice(t("options.replay"), isRefusal: false)) }
        let isTradable = underlying.isTradable
        let ranked = environment.isVolatilityRanked ? chain : nil
        if ranked == nil, let why = environment.volatilityRefusal { notices.append(TicketNotice(t("options.rank.missing", why), isRefusal: false)) }
        // No figure yet is no figure of zero (`A82`).
        let implied = chain.flatMap { $0.impliedVolatility > 0 ? "\(KeelFormat.decimal($0.impliedVolatility * 100, decimals: 1))%" : nil }
        let historical = snapshot?.historicalVolatility.map { "\(KeelFormat.decimal($0 * 100, decimals: 1))%" }
        let moving = expiry.flatMap { $0.expectedMove > 0 ? $0 : nil }
        let move = moving.map { "\u{00B1}$\(KeelFormat.decimal($0.expectedMove))" }
        let isOnThirtyDays = expiry.map { environment.expiriesOnThirtyDays.contains($0.id) } ?? false
        return OptionChainHeader(
            symbol: underlying.symbol,
            name: underlying.name ?? underlying.symbol,
            lastText: KeelFormat.price(quote?.shownPrice),
            changeText: change.map { "\(KeelFormat.priceChange($0, of: quote?.last)) (\(KeelFormat.percent(quote?.changePercent)))" }
                ?? environment.localizer.closeInPlaceOfChange(quote) ?? "",
            changeTone: change.map { $0 > 0 ? .up : $0 < 0 ? .down : .neutral } ?? .neutral,
            impliedVolatilityText: implied.map { t("options.iv", $0) },
            historicalVolatilityText: historical.map { t("options.hv", $0) },
            impliedVolatilityRank: ranked?.ivRank,
            rankText: ranked.map { t("options.rank.\($0.ivRankBand.rawValue)", String($0.ivRank)) },
            expectedMoveText: moving.map { t("options.expectedMove", move ?? "", phrases.expiryDay($0.tradeDate, daysLeft: $0.dte)) },
            volumeText: volumeText,
            greeksText: t("options.greeks"),
            notices: notices,
            buyTitle: t("options.buyShares"),
            sellTitle: t("options.sellShares"),
            tradeDisabledReason: isTradable
                ? (environment.gate.isAllowed ? nil : environment.gate.reason)
                : t("phrase.indexNotTradable"),
            impliedVolatilityHelp: t(isOnThirtyDays ? "options.help.thirtyDays" : "options.help.iv"),
            rankHelp: t("options.help.rank"),
            expectedMoveHelp: expiry.map {
                t("options.help.expectedMove", phrases.longDay($0.tradeDate)) + (isOnThirtyDays ? "\n" + t("options.help.thirtyDays") : "")
            },
            volumeHelp: volumeText.map { _ in
                t(environment.optionVolumeAverage == nil ? "options.help.volumeToday" : "options.help.volume", underlying.symbol)
            },
            greeksHelp: t("options.help.greeks"),
            impliedVolatilityValue: implied,
            historicalVolatilityValue: historical,
            expectedMoveValue: move,
            noticeHelps: noticeHelps
        )
    }

    /// What the figures that are still on their way will take: `IV 88.8%` and the others. Empty when all are there.
    public var figuresToCome: [String] {
        let known = header
        guard environment.underlying.isTradable, chain != nil else { return [] }
        return [
            known.impliedVolatilityText == nil ? t("options.iv", "88.8%") : nil,
            known.historicalVolatilityText == nil ? t("options.hv", "88.8%") : nil,
            known.expectedMoveText == nil ? expiry.map {
                t("options.expectedMove", "\u{00B1}$88.88", phrases.expiryDay($0.tradeDate, daysLeft: $0.dte))
            } : nil
        ].compactMap(\.self)
    }

    private var volumeText: String? {
        guard environment.underlying.isTradable, let today = environment.optionVolumeToday else { return nil }
        guard let average = environment.optionVolumeAverage else { return t("options.volumeToday", Self.short(today)) }
        return t("options.volume", Self.short(today), Self.short(average))
    }

    /// Buy Shares and Sell Shares open the order window.
    public func tradeShares(_ side: OrderSide) -> OptionChainAction? {
        header.tradeDisabledReason == nil ? .openTicket(environment.underlying, side: side) : nil
    }

    /// One contract of the chain on screen: the one the broker named for the row called `strike` (`OptionChainRow.place`), else the
    /// standard one.
    public func contract(strike: Double, right: OptionRight) -> Contract? {
        guard let expiry else { return nil }
        if let row = chain?.row(at: strike), row.callContract != nil || row.putContract != nil { return row.contract(right) }
        return try? Contract.option(
            underlying: environment.underlying.symbol,
            expiry: expiry.id,
            strike: strike,
            right: right,
            multiplier: expiry.multiplier,
            tradingClass: expiry.tradingClass
        )
    }

    /// The strikes and, among them, the line of the current price. A row is worked out when it is read.
    public func rows(width: Double) -> OptionChainRows {
        guard let chain, let expiry else { return OptionChainRows() }
        let columns = visibleColumns(width: width)
        let priceMask = OptionChainFigureBounds.priceColumnMask(for: columns)
        let hasBid = (priceMask & 1) != 0
        let hasAsk = (priceMask & 2) != 0
        let hasLast = (priceMask & 4) != 0
        let hasMark = (priceMask & 8) != 0

        let rawRows = chain.rows
        var strikes: [Double] = []
        strikes.reserveCapacity(rawRows.count)
        var firstInside: Int?
        var lastInside: Int?
        var decimals = 0
        var spotPlace: Int?
        var openingPlace: Int?
        let hasSpot = chain.spot > 0
        let lastClose = environment.lastClose
        var maxStrikeMag = -1.0
        var widestStrikeValue: Double?
        var priceTracker = OptionChainFigureBounds.PriceTracker()

        for index in rawRows.indices {
            let row = rawRows[index]
            strikes.append(row.place)
            if row.isInsideExpectedMove && !row.isBeingLookedUp {
                if firstInside == nil { firstInside = index }
                lastInside = index
            }
            let d = Self.strikeDecimals(step: row.strike)
            if d > decimals { decimals = d }
            if hasSpot && spotPlace == nil && row.strike > chain.spot { spotPlace = index }
            if let lastClose, openingPlace == nil && row.strike >= lastClose { openingPlace = index }
            let strikeMag = abs(row.strike)
            if strikeMag > maxStrikeMag {
                maxStrikeMag = strikeMag
                widestStrikeValue = row.strike
            }
            if hasBid {
                priceTracker.consider(row.call.bid)
                priceTracker.consider(row.put.bid)
            }
            if hasAsk {
                priceTracker.consider(row.call.ask)
                priceTracker.consider(row.put.ask)
            }
            if hasLast {
                priceTracker.consider(row.call.last)
                priceTracker.consider(row.put.last)
            }
            if hasMark {
                priceTracker.consider(row.call.mark)
                priceTracker.consider(row.put.mark)
            }
        }
        if hasSpot && spotPlace == nil { spotPlace = rawRows.count }

        let legs = Dictionary(builder.legs.map { ($0.mergeKey, $0.quantity) }, uniquingKeysWith: +)
        let held = Dictionary(environment.positions.map { ($0.contract.id, $0.quantity.wholeShares) }, uniquingKeysWith: +)
        let working = Set(environment.workingOrders.filter { $0.status.isWorking }.flatMap { order in
            [order.contract.id] + order.comboLegs.compactMap { $0.contract?.id }
        })
        let cursor = isFocused ? currentCursor : nil
        let day = phrases.shortDay(expiry.tradeDate)
        let context = RowContext(
            chain: chain,
            expiry: expiry,
            columns: columns,
            legs: legs,
            held: held,
            working: working,
            firstInside: firstInside,
            lastInside: lastInside,
            // Around the price an expiry has finer steps than far from it: the finest one says how a strike is written.
            decimals: decimals,
            cursor: cursor,
            day: day
        )
        let spot = hasSpot ? spotRow(chain) : nil
        let figureBounds = OptionChainFigureBounds(
            price: priceTracker.best(),
            strike: widestStrikeValue.map { OptionChainFigureCandidate(value: $0, decimals: decimals) },
            spotText: spot?.priceText ?? "",
            priceColumnMask: priceMask
        )
        let diffSnapshot = OptionChainRowsDiffSnapshot(
            shared: OptionChainRowsDiffSnapshot.Shared(
                symbol: environment.underlying.symbol,
                language: environment.localizer.language,
                nowDay: EasternWallTime(date: environment.now).calendarDate,
                expiry: expiry,
                columns: columns,
                legs: legs,
                held: held,
                working: working,
                firstInside: firstInside,
                lastInside: lastInside,
                decimals: decimals,
                day: day
            ),
            atmIndex: chain.atmIndex,
            cursor: cursor,
            rawRows: rawRows
        )
        return OptionChainRows(
            strikes: strikes,
            // Without a price there is no line of the price, and the chain opens at the last close.
            spotPlace: spotPlace,
            spot: spot,
            openingPlace: openingPlace,
            figureBounds: figureBounds,
            diffSnapshot: diffSnapshot
        ) { strikeRow($0, context) }
    }

    /// What all rows of a chain share.
    private struct RowContext: Sendable {
        let chain: OptionChain
        let expiry: OptionExpirationSpec
        let columns: [OptionChainColumn]
        let legs: [String: Int]
        let held: [String: Int]
        let working: Set<String>
        let firstInside: Int?
        let lastInside: Int?
        let decimals: Int
        let cursor: OptionChainCursor?
        let day: String
    }

    private func strikeRow(_ index: Int, _ context: RowContext) -> OptionStrikeRow {
        let row = context.chain.rows[index]
        func side(_ right: OptionRight) -> (cells: [OptionCell], contractId: String, name: String) {
            let quote = right == .call ? row.call : row.put
            let contract = contract(strike: row.place, right: right)
            let name = contract.map { phrases.contractName($0) } ?? ""
            let leg = StrategyLeg.option(right: right, strike: row.strike, quantity: 1, expiryId: context.expiry.id)
            let inStrategy = row.isAdjustedNonStandard ? 0 : context.legs[leg.mergeKey] ?? 0
            let cells = (right == .call ? Self.callOrder(context.columns) : context.columns).map { column in
                row.isBeingLookedUp ? unknownCell(column, quote, isInTheMoney: right == .call ? row.isCallInTheMoney : row.isPutInTheMoney) : cell(
                    column,
                    quote: quote,
                    name: name,
                    legQuantity: inStrategy,
                    isInTheMoney: right == .call ? row.isCallInTheMoney : row.isPutInTheMoney,
                    isCursor: context.cursor.map { $0.strike == row.place && $0.cell.right == right && ($0.cell.side == .buy ? .ask : .bid) == column } ?? false
                )
            }
            return (cells, contract?.id ?? "", name)
        }
        let call = side(.call), put = side(.put)
        var tags: [OptionStrikeTag] = []
        for (kind, side, letter) in [(OptionStrikeTag.Kind.heldCall, call, "C"), (.heldPut, put, "P")] {
            guard let quantity = context.held[side.contractId], quantity != 0 else { continue }
            tags.append(OptionStrikeTag(
                id: kind,
                text: "\(quantity > 0 ? "+" : KeelFormat.minusSign)\(KeelFormat.integer(abs(quantity)))\(letter)",
                help: t(quantity > 0 ? "options.tag.held" : "options.tag.short", KeelFormat.integer(abs(quantity)), side.name)
            ))
        }
        if context.working.contains(call.contractId) || context.working.contains(put.contractId) {
            tags.append(OptionStrikeTag(id: .working, text: "W", help: t("options.tag.working")))
        }
        if row.isAdjustedNonStandard || row.call.isAdjustedNonStandard || row.put.isAdjustedNonStandard {
            tags.append(OptionStrikeTag(id: .adjusted, text: t("options.tag.adjusted"), help: t("options.tag.adjustedHelp")))
        }
        // The band runs from the first listed strike inside the move to the last one: a row in doubt has no end of it.
        let isInside = row.isBeingLookedUp
            ? index > context.firstInside ?? .max && index < context.lastInside ?? .min : row.isInsideExpectedMove
        return OptionStrikeRow(
            id: row.place,
            strikeText: KeelFormat.decimal(row.strike, decimals: context.decimals),
            tags: tags,
            isAtTheMoney: index == context.chain.atmIndex,
            isInsideExpectedMove: isInside,
            isFirstInside: index == context.firstInside,
            isLastInside: index == context.lastInside,
            help: row.isBeingLookedUp ? t("options.strike.lookedUp") : isInside ? t("options.insideMove", context.day) : nil,
            calls: call.cells,
            puts: put.cells,
            isBeingLookedUp: row.isBeingLookedUp
        )
    }

    /// A cell of a strike that may not exist: a price that has come is shown, and nothing can be clicked.
    private func unknownCell(_ column: OptionChainColumn, _ quote: OptionChainQuote, isInTheMoney: Bool) -> OptionCell {
        let known = cell(column, quote: quote, name: "", legQuantity: 0, isInTheMoney: isInTheMoney, isCursor: false)
        return OptionCell(
            id: column, text: known.text == KeelFormat.emDash ? "\u{2026}" : known.text, legText: nil, legHelp: nil, isInTheMoney: isInTheMoney,
            isCursor: false, help: t("options.strike.lookedUp"), legSide: nil, isStanding: true
        )
    }

    /// Strikes in whole dollars, halves or quarters.
    static func strikeDecimals(step: Double) -> Int {
        if abs(step - step.rounded()) < 1e-9 { return 0 }
        return abs(step * 10 - (step * 10).rounded()) < 1e-9 ? 1 : 2
    }

    private func spotRow(_ chain: OptionChain) -> OptionSpotRow {
        let shares = builder.legs.filter { $0.kind == .stock }.reduce(0) { $0 + $1.quantity }
        return OptionSpotRow(
            priceText: KeelFormat.price(chain.spot),
            buyTitle: t("options.spot.buy"),
            sellTitle: t("options.spot.sell"),
            legText: shares == 0 ? nil : t(
                "options.spot.shares",
                "\(shares > 0 ? "+" : KeelFormat.minusSign)\(KeelFormat.integer(abs(shares)))"
            ),
            standingHelp: environment.standing.map { environment.localizer.standingHelp($0, now: environment.now) }
        )
    }

    private func cell(
        _ column: OptionChainColumn,
        quote: OptionChainQuote,
        name: String,
        legQuantity: Int,
        isInTheMoney: Bool,
        isCursor: Bool
    ) -> OptionCell {
        let side: OrderSide? = column == .ask ? .buy : column == .bid ? .sell : nil
        var help: String?
        let text: String
        switch column {
        case .bid, .ask:
            let price = column == .bid ? quote.bid : quote.ask
            text = KeelFormat.decimal(price)
            help = name.isEmpty ? nil
                : price == nil ? t("options.net.noQuote", name)
                : quote.isAdjustedNonStandard ? t("options.adjusted.notInStrategy")
                : t(column == .ask ? "options.cell.buy" : "options.cell.sell", name, text)
        case .last: text = KeelFormat.decimal(quote.last)
        case .mark: text = KeelFormat.decimal(quote.mark)
        case .iv: text = quote.impliedVolatility.map { KeelFormat.decimal($0 * 100, decimals: 1) } ?? KeelFormat.emDash
        case .delta: text = KeelFormat.decimal(quote.delta)
        case .gamma: text = KeelFormat.decimal(quote.gamma, decimals: 4)
        case .theta: text = KeelFormat.decimal(quote.theta, decimals: 3)
        case .vega: text = KeelFormat.decimal(quote.vega, decimals: 3)
        case .openInterest: text = Self.count(quote.openInterest)
        case .volume: text = Self.count(quote.volume)
        }
        if [.iv, .delta, .gamma, .theta, .vega].contains(column), text == KeelFormat.emDash {
            help = quote.missingGreeksReason.map(phrases.text) ?? t("options.fact.notComputed")
        }
        let standing = text == KeelFormat.emDash ? nil : quote.standingSince
        if let standing {
            let isExplained = [.farm, .connection, .otherSession].contains(quote.standstill?.reason)
            let since = isExplained
                ? environment.localizer.standingHelp(quote.standstill ?? QuoteStanding(since: standing, reason: .notYet), now: environment.now)
                : t("options.cell.standing", environment.localizer.formattedTime(of: standing))
            help = help.map { "\($0)\n\(since)" } ?? since
        }
        if quote.isDelayed, text != KeelFormat.emDash { help = [help, t("options.help.delayed")].compactMap(\.self).joined(separator: "\n") }
        let isLeg = side.map { ($0 == .buy) == (legQuantity > 0) && legQuantity != 0 } ?? false
        let legCount = KeelFormat.integer(abs(legQuantity))
        return OptionCell(
            id: column,
            text: text,
            legText: isLeg ? "\(legQuantity > 0 ? "+" : KeelFormat.minusSign)\(legCount)" : nil,
            legHelp: isLeg ? t(legQuantity > 0 ? "options.cell.inStrategyBuy" : "options.cell.inStrategySell", legCount) : nil,
            isInTheMoney: isInTheMoney,
            isCursor: isCursor,
            help: help,
            legSide: side,
            isStanding: standing != nil
        )
    }

    /// `8,120`, from ten thousand on `12.4K` and from a hundred thousand on `107K`.
    private static func count(_ value: Int?) -> String {
        guard let value else { return KeelFormat.emDash }
        return value >= 10_000 ? short(value) : KeelFormat.integer(value)
    }

    /// `12.4K`, `182K`, `1.4M`.
    private static func short(_ value: Int) -> String { KeelFormat.compact(Double(value)).uppercased() }
}

// MARK: - Clicks, Menu and Keys

extension OptionChainViewModel {
    /// The hours options have at the most, 7:30 to 9:25 AM and 9:30 AM to 4:15 PM (`HOURS-SPEC.md`): what stands until IBKR has named a
    /// contract of this stock with its own.
    private static let longestHours = SessionSchedule(profile: .extendedOptions, hasEarlySession: false)

    private var areOptionsClosed: Bool {
        Self.areClosed(environment.schedule, isNamed: environment.areHoursNamed, at: environment.now)
    }

    static func areClosed(_ schedule: SessionSchedule, isNamed: Bool, at now: Date) -> Bool {
        schedule.session(at: now) == .closed && (isNamed || longestHours.session(at: now) == .closed)
    }

    /// A click on Ask buys one contract into the strategy, on Bid sells one: the same cell again stacks, the other one
    /// nets, and at zero the leg is gone.
    @discardableResult
    public mutating func clickCell(strike: Double, right: OptionRight, side: OrderSide) -> Bool {
        guard let chain, let expiry, let row = chain.row(at: strike), !row.isBeingLookedUp else { return false }
        cursor = OptionChainCursor(strike: strike, cell: Self.cell(right: right, side: side))
        // An adjusted contract delivers something else than 100 shares: no payoff can be drawn with the others (`A93`).
        guard !row.isAdjustedNonStandard, row.isListed(right) else { return false }
        let quote = row.quote(right)
        builder.add(
            StrategyLeg.option(
                right: right,
                strike: strike,
                quantity: 1,
                price: quote.mid,
                bid: quote.bid,
                ask: quote.ask,
                impliedVolatility: quote.impliedVolatility,
                dte: Double(expiry.dte),
                expiryId: expiry.id,
                symbol: environment.underlying.symbol,
                multiplier: expiry.multiplier
            ),
            quantity: side == .buy ? 1 : -1
        )
        return true
    }

    /// `Buy 100 sh` and `Sell 100 sh` on the line of the current price.
    public mutating func addShares(_ side: OrderSide) {
        builder.addShares(side)
    }

    /// Why a click on this contract makes no leg: IBKR's adjusted contracts are traded by themselves. Nil for any other.
    public func reasonNoLeg(strike: Double, right: OptionRight) -> String? {
        guard let row = chain?.row(at: strike), !row.isBeingLookedUp, row.isAdjustedNonStandard, row.isListed(right) else { return nil }
        return t("options.adjusted.noLeg")
    }

    private static func cell(right: OptionRight, side: OrderSide) -> OptionChainCursor.Cell {
        switch (right, side) {
        case (.call, .sell): .callBid
        case (.call, .buy): .callAsk
        case (.put, .sell): .putBid
        case (.put, .buy): .putAsk
        }
    }

    /// The menu of one contract: the option ticket, the strategy, an alert, exercise.
    public func menu(strike: Double, right: OptionRight) -> [OptionContractMenuItem] {
        guard let contract = contract(strike: strike, right: right), chain?.row(at: strike)?.isBeingLookedUp != true else { return [] }
        let name = phrases.contractName(contract)
        let gate = environment.gate.isAllowed ? nil : environment.gate.reason
        let probe = StrategyLeg.option(right: right, strike: strike, quantity: 1, expiryId: contract.option?.expiry)
        let isAdjusted = chain?.row(at: strike)?.isAdjustedNonStandard ?? false
        let adjustedReason = isAdjusted ? t("options.adjusted.notInStrategy") : nil
        let isLeg = !isAdjusted && builder.legs.contains { $0.mergeKey == probe.mergeKey }
        func item(
            _ id: String,
            _ title: String,
            _ command: OptionContractMenuItem.Command,
            _ reason: String? = nil,
            startsSection: Bool = false
        ) -> OptionContractMenuItem {
            OptionContractMenuItem(id: id, title: title, command: command, disabledReason: reason, startsSection: startsSection)
        }
        return [
            item("buy", t("options.menu.buy", name), .perform(.openTicket(contract, side: .buy)), gate),
            item("sell", t("options.menu.sell", name), .perform(.openTicket(contract, side: .sell)), gate),
            item("addLong", t("options.menu.addLong", name), .addLeg(.buy), adjustedReason, startsSection: true),
            item("addShort", t("options.menu.addShort", name), .addLeg(.sell), adjustedReason),
            item("remove", t("options.menu.remove"), .removeLeg, isLeg ? nil : t("options.menu.notInStrategy")),
            item("alert", t("options.menu.alert"), .perform(.addAlert(contract)), startsSection: true),
            item(
                "exercise",
                t("options.menu.exercise"),
                .perform(.reviewExercise(contract)),
                OrderReviewViewModel.exerciseReason(
                    contract: contract,
                    held: environment.held(contract),
                    localizer: environment.localizer
                ) ?? gate
            )
        ]
    }

    /// Runs a menu item. What the page has to do comes back.
    public mutating func choose(_ item: OptionContractMenuItem, strike: Double, right: OptionRight) -> OptionChainAction? {
        guard item.isEnabled else { return nil }
        switch item.command {
        case .perform(let action):
            return action
        case .addLeg(let side):
            clickCell(strike: strike, right: right, side: side)
        case .removeLeg:
            builder.remove(StrategyLeg.option(right: right, strike: strike, quantity: 1, expiryId: expiryId).mergeKey)
        }
        return nil
    }

    // MARK: Keyboard

    public mutating func setFocused(_ isFocused: Bool) {
        self.isFocused = isFocused
    }

    /// The contract the keyboard stands on; Quick Look previews it.
    public var contractUnderCursor: Contract? {
        guard isFocused, let cursor = currentCursor else { return nil }
        return contract(strike: cursor.strike, right: cursor.cell.right)
    }

    /// Moves the cursor to `contract` of the expiry on show.
    public mutating func moveCursor(to contract: Contract) {
        guard let option = contract.option, option.expiry == expiryId else { return }
        let place = chain.flatMap { chain in chain.index(of: contract).map { chain.rows[$0].place } } ?? option.strike
        cursor = OptionChainCursor(strike: place, cell: Self.cell(right: option.right, side: currentCursor?.cell.side ?? .buy))
    }

    /// The cursor, or the Ask of the call at the money before it was moved.
    var currentCursor: OptionChainCursor? {
        guard let chain, chain.rows.contains(where: { !$0.isBeingLookedUp }) else { return nil }
        if let cursor, chain.row(at: cursor.strike)?.isBeingLookedUp == false { return cursor }
        return OptionChainCursor(strike: chain.rows[chain.atmIndex].place, cell: cursor?.cell ?? .callAsk)
    }

    public enum KeyOutcome: Sendable, Hashable {
        case ignored, handled
        case perform(OptionChainAction)
    }

    /// ← → change the expiry, ⌥← ⌥→ the cell, ↑ ↓ the strike; Return adds the leg. B and S open the option ticket for the
    /// contract under the cursor.
    public mutating func handleKey(_ event: KeyInputEvent) -> KeyOutcome {
        guard isFocused, !event.isEditingText else { return .ignored }
        if showsExpiries, event.modifiers.isEmpty, event.key == .arrowLeft || event.key == .arrowRight {
            // Also while the strikes of the expiry before are still on their way.
            stepExpiry(by: event.key == .arrowRight ? 1 : -1)
            return .handled
        }
        guard let chain, var next = currentCursor else { return .ignored }
        if event.modifiers == [.option], event.key == .arrowLeft || event.key == .arrowRight {
            let index = next.cell.rawValue + (event.key == .arrowRight ? 1 : -1)
            next.cell = OptionChainCursor.Cell(rawValue: min(max(index, 0), 3)) ?? next.cell
            cursor = next
            return .handled
        }
        guard event.modifiers.isEmpty else { return .ignored }
        switch event.key {
        case .arrowUp, .arrowDown:
            let index = chain.rows.firstIndex { $0.place == next.strike } ?? chain.atmIndex
            // Over the strikes that may not exist to the next one that does.
            let beyond = event.key == .arrowDown ? Array(chain.rows.indices.suffix(from: index).dropFirst()) : chain.rows.indices.prefix(index).reversed()
            if let found = beyond.first(where: { !chain.rows[$0].isBeingLookedUp }) { next.strike = chain.rows[found].place }
            cursor = next
            return .handled
        case .return:
            clickCell(strike: next.strike, right: next.cell.right, side: next.cell.side)
            return .handled
        case .letter("b"), .letter("s"):
            guard environment.gate.isAllowed, let contract = contract(strike: next.strike, right: next.cell.right) else {
                return .ignored
            }
            return .perform(.openTicket(contract, side: event.key == .letter("b") ? .buy : .sell))
        default:
            return .ignored
        }
    }
}

extension OptionChainEnvironment {
    /// Since when and why the price of the underlying stands still; `nil` for a live one and while a past day is replayed.
    public var standing: QuoteStanding? { isReplaying ? nil : quote?.standstill }
}
