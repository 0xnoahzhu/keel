import Foundation
import KeelDomain
import KeelStorage

// MARK: - Peek Command Actions (`PANEL.md` R10: Never Sends an Order Directly to Broker)

/// Semantic action dispatched by a Peek command-bar button, `More` menu item, or `Return` / `Open` (`PANEL.md` §3.1, §W.9, R10).
///
/// Every order-creating or order-modifying case routes to `OrderDraft` (Order Window), in-window Order Review,
/// Option Chain, or a confirmation alert — never transmitting an order directly to `KeelBroker`.
public enum PeekCommandAction: Sendable, Hashable, Codable {
    case addToPosition(symbol: String, side: OrderSide)
    case reducePosition(symbol: String, side: OrderSide, quantity: Int)
    case closePositionReview(positionId: String)
    case openOptionChain(symbol: String, focusContract: Contract?)
    case addProtectiveStop(symbol: String, side: OrderSide, quantity: Int, stopPrice: Double)
    case modifyOrder(orderId: String)
    case cancelOrder(orderId: String)
    case openAlertWindow(symbol: String, positionId: String?, isOptionPosition: Bool)
    case buySymbol(symbol: String, optionContract: Contract?)
    case sellSymbol(symbol: String, optionContract: Contract?)
    case openSymbolOnTrade(symbol: String)
    case replayMoment(tradeDate: TradeDate, relativeMinuteET: Int, symbol: String?)
    case buyOrSellFillAgain(symbol: String, side: OrderSide, quantity: Int, optionContract: Contract?)
    case showOrderInPortfolio(orderId: String?, symbol: String)
    case showCancelledInPortfolio(orderId: String)
    case placeCancelledAgain(orderId: String, symbol: String)
    case addOptionToStrategy(contract: Contract)
    case notificationPrimary(notificationId: String)
    case toggleNotificationRead(notificationId: String, markAsRead: Bool)
    case markNotificationHandled(notificationId: String)
    case deleteNotification(notificationId: String)
    case openPositionsAsCharts(positionIds: [String], symbols: [String])
    case editAlert(alertId: String)
    case toggleAlertEnabled(alertId: String, isEnabled: Bool)
    case deleteAlert(alertId: String)
    case showSymbolInPeek(symbol: String)
    case openPortfolio

    /// Returns `true` when this action opens an order ticket, review, or cancel confirmation rather than navigating or reading.
    public var isTradeMutationEntryPoint: Bool {
        switch self {
        case .addToPosition,
             .reducePosition,
             .closePositionReview,
             .addProtectiveStop,
             .modifyOrder,
             .cancelOrder,
             .buySymbol,
             .sellSymbol,
             .buyOrSellFillAgain,
             .placeCancelledAgain,
             .addOptionToStrategy:
            return true
        case .openOptionChain,
             .openAlertWindow,
             .openSymbolOnTrade,
             .replayMoment,
             .showOrderInPortfolio,
             .showCancelledInPortfolio,
             .notificationPrimary,
             .toggleNotificationRead,
             .markNotificationHandled,
             .deleteNotification,
             .openPositionsAsCharts,
             .editAlert,
             .toggleAlertEnabled,
             .deleteAlert,
             .showSymbolInPeek,
             .openPortfolio:
            return false
        }
    }
}

// MARK: - Shared Panel Chrome View Models (`PANEL.md` §2 Regions 1, 2, 3, 5, 6)

/// Region 1 (`38 pt` high): Title bar with close button, kind glyph, title, kind label, and `Open` (`Return`) button.
///
/// Per `PANEL.md` v2.3 #7, there is no pager in the title bar.
public struct PeekTitleBarViewModel: Sendable, Hashable, Codable {
    public let glyphName: String
    public let glyphTone: PeekSemanticTone
    public internal(set) var title: String
    public let kindLabel: String
    public let hasOpenButton: Bool
    public internal(set) var openTooltip: String
    public let dragTooltip: String
    public var hasPager: Bool { false }

    public init(
        glyphName: String,
        glyphTone: PeekSemanticTone = .plain,
        title: String,
        kindLabel: String,
        hasOpenButton: Bool = true,
        openTooltip: String,
        dragTooltip: String
    ) {
        self.glyphName = glyphName
        self.glyphTone = glyphTone
        self.title = title
        self.kindLabel = kindLabel
        self.hasOpenButton = hasOpenButton && !openTooltip.isEmpty
        self.openTooltip = openTooltip
        self.dragTooltip = dragTooltip
    }
}

/// Right-hand column mode of Region 2 (`Head`, `PANEL.md` §2 region 2 & §W.5).
public enum PeekHeadRightColumnMode: String, Sendable, Hashable, Codable {
    /// Standard quote block (`last`, `change`, `Bid × Ask` or `Replay <time>`, session chip + time).
    case quote = "last"
    /// Side figures without repeating `last` when the answer line already IS the last price (Kinds 3 & 10).
    case side = "side"
    /// No right-hand column; the answer line may use the full `488 pt` content width (Kinds 8, 9, 11).
    case none = "none"
}

/// One key-value row in `PeekHeadRightColumnMode.side` (`Bid × ask`, `Volume`, `Regular range`, or `Replayed`).
public struct PeekSideKeyValue: Sendable, Hashable, Codable, Identifiable {
    public var id: String { label }
    public internal(set) var label: String
    public internal(set) var value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Right-hand quote or side-figures column inside `PeekHeadViewModel` (`QP.quote` / `QP.side`).
public struct PeekHeadQuoteColumnViewModel: Sendable, Hashable, Codable {
    public let symbol: String
    public let hasSymbolPrefix: Bool
    public internal(set) var lastText: String
    public internal(set) var changeText: String
    public let changeTone: PeekSemanticTone
    public let changeColorRole: SemanticColorRole
    public internal(set) var bidAskOrReplayText: String
    public internal(set) var sizesText: String
    public internal(set) var sideRows: [PeekSideKeyValue]
    public internal(set) var sessionLabel: String
    public internal(set) var sessionTooltip: String
    public internal(set) var timeText: String
    /// No new price comes: `sessionLabel` says so in place of the session, and the prices are drawn pale.
    public var isFrozen = false
    /// Trading is halted: `sessionLabel` says so in place of the session (`A102`).
    public var isHalted = false
}

/// Region 2 (`94 pt` high): Identity eyebrow, 22 pt answer figure + word + optional capsule pill, plain sentence, and optional right column.
public struct PeekHeadViewModel: Sendable, Hashable, Codable {
    public internal(set) var eyebrowBold: String
    public internal(set) var eyebrowMuted: String
    public internal(set) var answerValue: String
    public let answerTone: PeekSemanticTone
    public let answerColorRole: SemanticColorRole
    public let answerWord: String
    public let answerWordTone: PeekSemanticTone
    public let answerWordColorRole: SemanticColorRole
    public let pillText: String?
    public let pillTone: PeekSemanticTone
    public let pillColorRole: SemanticColorRole
    public internal(set) var sentence: String
    public let rightColumnMode: PeekHeadRightColumnMode
    public internal(set) var quoteColumn: PeekHeadQuoteColumnViewModel?
    /// The big figure is reckoned from a price that stands still: it is drawn pale, as that price.
    public internal(set) var isAnswerStanding = false
    /// After the sentence, for a position in a stock: a click opens Details.
    public internal(set) var dilutedCost: DilutedCostViewModel?
    public let answerPixelBudget: Double
    public let estimatedAnswerPixelWidth: Double
    /// The grey words beside the symbol are the name of a company. A name is not a sentence: it stays letter for letter.
    var isMutedAName = false
    /// The sentence is in the user's language already, with IBKR's own words in it.
    var isSentenceWorded = false

    public var fitsAnswerWidthBudget: Bool {
        estimatedAnswerPixelWidth <= answerPixelBudget
    }
}

/// Single tab button inside `PeekTabRowViewModel` (`Overview`, `Book`, `News`, `Details`).
public struct PeekTabItemViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: PeekTabId
    public let title: String
    public let isSelected: Bool
}

/// Right-side segmented control inside `PeekTabRowViewModel` (`1D · 5D · 1M · 1Y`, `Payoff | Price`, or none).
public enum PeekRightSegmentControlKind: Sendable, Hashable, Codable {
    case none
    case chartRange(selected: PeekChartRange)
    case contractPicture(selected: PeekContractPictureMode)
}

/// Segment item inside the right-side segmented control of `PeekTabRowViewModel`.
public struct PeekRightSegmentItemViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let tooltip: String
    public let isSelected: Bool
    public let tooltipAlignment: PeekTooltipAlignment
}

/// Region 3 (`36 pt` high): View tabs on the left and chart-range / contract-picture segmented switch on the right (`QP.tabs`).
///
/// On non-chart tabs (`Book`, `News`, `Details`), `isRightControlHiddenKeepingPlace` is `true` so the tabs never jump (`PANEL.md` §2 region 3).
public struct PeekTabRowViewModel: Sendable, Hashable, Codable {
    public let isVisible: Bool
    public let hasMultipleTabs: Bool
    public let activeTab: PeekTabId
    public let tabs: [PeekTabItemViewModel]
    public let rightControlKind: PeekRightSegmentControlKind
    public let rightControlAccessibilityLabel: String
    public let isRightControlHiddenKeepingPlace: Bool
    public let rightSegments: [PeekRightSegmentItemViewModel]
}

/// Visible command button in Region 5 (`QP.cmds`, at most 4 buttons + optional `More ⋯`).
public struct PeekCommandButtonViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public internal(set) var keyCap: String?
    public var hasKeyCap: Bool { keyCap != nil }
    public internal(set) var tooltip: String
    public let tooltipAlignment: PeekTooltipAlignment
    public let action: PeekCommandAction
    public let isEnabled: Bool
    public internal(set) var disabledReason: String?

    public init(
        id: String,
        title: String,
        keyCap: String? = nil,
        tooltip: String,
        tooltipAlignment: PeekTooltipAlignment = .center,
        action: PeekCommandAction,
        isEnabled: Bool = true,
        disabledReason: String? = nil
    ) {
        self.id = id
        self.title = title
        let trimmedKey = keyCap?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.keyCap = (trimmedKey?.isEmpty == false) ? trimmedKey : nil
        self.tooltip = tooltip
        self.tooltipAlignment = tooltipAlignment
        self.action = action
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
    }
}

/// Overflow menu item inside the `More` (`⋯`) popover menu of Region 5 (`panel-cmds.html`).
public struct PeekMoreMenuItemViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let action: PeekCommandAction
    public let isEnabled: Bool
    public internal(set) var disabledReason: String?

    public init(
        id: String,
        title: String,
        action: PeekCommandAction,
        isEnabled: Bool = true,
        disabledReason: String? = nil
    ) {
        self.id = id
        self.title = title
        self.action = action
        self.isEnabled = isEnabled
        self.disabledReason = disabledReason
    }
}

/// Region 5 (`50 pt` high): Up to 4 primary action buttons + optional `More` (`⋯`) overflow menu (`PANEL.md` §2 region 5 & §W.9).
public struct PeekCommandBarViewModel: Sendable, Hashable, Codable {
    public internal(set) var buttons: [PeekCommandButtonViewModel]
    public let hasMoreButton: Bool
    public let isMoreMenuOpen: Bool
    public internal(set) var moreTooltip: String
    public internal(set) var moreItems: [PeekMoreMenuItemViewModel]
}

/// Region 6 (`28 pt` high when shown): One-line consequence or provenance note at the bottom of the panel (`QP.foot`).
public struct PeekFooterViewModel: Sendable, Hashable, Codable {
    public let isVisible: Bool
    public internal(set) var text: String
    public let iconName: String

    public init(isVisible: Bool, text: String, iconName: String = "info") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isVisible = isVisible && !trimmed.isEmpty
        self.text = trimmed
        self.iconName = iconName
    }
}

// MARK: - Kind 2 (`optionpos`) Time-Left Strip & Kind 11 (`several`) Comparison Table Models

/// One calendar-day cell in Kind 2's `Time left` strip (`optionpos-time.html`).
public struct PeekOptionDayCellViewModel: Sendable, Hashable, Codable, Identifiable {
    public var id: TradeDate { date }
    public let date: TradeDate
    public let isTradingDay: Bool
    public let isToday: Bool
    public let isExpiryDay: Bool
}

/// Wide `Time left` calendar-day strip shown above the 4 Overview facts on Kind 2 (`QK2`, `optionpos-time.html`).
public struct PeekOptionTimeLeftStripViewModel: Sendable, Hashable, Codable {
    public internal(set) var label: String
    public let days: [PeekOptionDayCellViewModel]
    public internal(set) var valueText: String
    public internal(set) var noteText: String
    public internal(set) var accessibilityLabel: String
    public internal(set) var tooltip: String
}

/// Single row in Kind 11's multi-position comparison table (`several-table.html`).
public struct PeekSeveralTableRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let positionId: String
    public internal(set) var symbolText: String
    public let swatchStyle: PeekPlotLineStyle?
    public let dayChangePercentText: String
    public let dayChangeTone: PeekSemanticTone
    public let dayChangeColorRole: SemanticColorRole
    public let dayPnLText: String
    public let dayPnLTone: PeekSemanticTone
    public let dayPnLColorRole: SemanticColorRole
    public let unrealizedText: String
    public let unrealizedTone: PeekSemanticTone
    public let unrealizedColorRole: SemanticColorRole
    public let marketValueText: String
    public let netLiqShareText: String
}

/// Comparison table shown below the rebased `%` multi-series chart on Kind 11 (`QK11`, `several-table.html`).
public struct PeekSeveralComparisonTableViewModel: Sendable, Hashable, Codable {
    public internal(set) var symbolHeaderTitle: String
    public let isScrollableWithBottomFade: Bool
    public internal(set) var rows: [PeekSeveralTableRowViewModel]
}

// MARK: - Internal Kind Builder Payload & Shared Build Context

internal struct PeekKindPayload: Sendable {
    let kind: PeekKind
    var accessibilityLabel: String
    let bodyHeight: Double
    let usesScrollShadowOnActiveTab: Bool
    var titleBar: PeekTitleBarViewModel
    var head: PeekHeadViewModel
    let tabRow: PeekTabRowViewModel
    var stage: PeekStageViewModel
    var optionTimeLeftStrip: PeekOptionTimeLeftStripViewModel?
    var overviewFacts: [PeekFactRowViewModel]
    var severalTable: PeekSeveralComparisonTableViewModel?
    var bookTab: PeekBookTabViewModel?
    var newsItems: [PeekNewsItemViewModel]
    var newsSourceCaption: String?
    var detailGroups: [PeekDetailGroupViewModel]
    var commandBar: PeekCommandBarViewModel
    var footer: PeekFooterViewModel
    let openReturnAction: PeekCommandAction
    /// Alert-specific presentation body (`A164`), populated when `kind == .alert`.
    var alertPreview: PeekAlertPreviewViewModel? = nil
    /// The builder wrote it in the user's language already: nothing in it is read again.
    var isWorded = false
}

internal struct PeekBuildContext: Sendable {
    let clock: PeekClockSnapshot
    let account: AccountFigures
    let positions: [Position]
    let positionRowsById: [String: PositionRow]
    let openOrders: [Order]
    let completedOrders: [CompletedOrder]
    let executions: [OrderExecution]
    let alerts: [AlertRule]
    let watchlists: [WatchlistSet]
    let notificationEntries: [StoredNotificationEntry]
    /// The hub's answers to what the open tab asked for.
    let market: PeekMarketData
    let present: PeekPresentAccount
    let orderPlacedAtById: [String: Date]
    /// Bid and ask at the moment of a fill, by its id, as far as IB has answered (`KeelBroker.quoteAtFill`).
    let fillQuotes: [String: BidAskSnapshot]
    let activeWorkspaceSymbol: String
    let preferredTab: PeekTabId
    let selectedRange: PeekChartRange
    let contractPictureMode: PeekContractPictureMode
    let isMoreMenuOpen: Bool
    let isDocked: Bool
    let riseAndFall: RiseAndFallColorChoice
    let orderWording: OrderWordingChoice
    let tradeGate: TradeActionGate
    let ownClientId: Int
    /// What IBKR said last about each working order (G01).
    let orderNotices: [String: OrderBrokerNotice]
    let localizer: Localizer
    let phraseBook: PhraseBook
    /// Keel is not connected and shows today. `lostText` is the time the connection was lost.
    var isDisconnected = false
    var areServersAway = false
    var lostText: String?
    /// Why no working order is shown while Keel does not know them (`A107`).
    var ordersNotKnownText: String?
    /// `false`: IBKR's list of the positions has not come on this connection, and none in it means nothing.
    var arePositionsKnown = true
    /// Of the stock position in the preview, in the user's language.
    var dilutedCost: DilutedCostViewModel?
    /// Why a symbol has no price of this moment (`A94`); empty in a replay and without a connection.
    var priceReasons: [String: PriceReason] = [:]
    /// The symbols whose candles come late: their chart is as old as one of a delayed quote.
    var lateCandles: Set<String> = []
    /// The prices of the positions in the preview stand still, and so does what is reckoned from them.
    var isPositionStanding = false
    /// Headline IDs and article IDs read on Trade or in the preview (shared set, `A239` P2).
    var readArticleIds: Set<String> = []

    /// `Frozen since 1:53:48 PM`, for the kinds whose head has no price beside it.
    var frozenText: String? {
        isDisconnected ? lostText.map(phraseBook.frozenSince) ?? localizer.string("common.frozen") : nil
    }

    /// The line under a last price: the session and the time of now, or since when the price stands still.
    func timeOfLast(_ quote: Quote?) -> String {
        // A delayed price is not one of now, and IBKR does not say how old it is.
        if clock.isLive, !isDisconnected, quote?.feedKind.isDelayed == true, quote?.standstill?.since == nil { return localizer.string("phrase.delayed") }
        guard clock.isLive, let standing = quote?.standstill, standing.since != nil else {
            return "\(clock.sessionLabel) \u{00B7} \(clock.formattedTime)"
        }
        // Without a connection the time is that of its loss, as in the head.
        return frozenText ?? localizer.standingMark(standing, now: clock.timestamp)
    }

    /// Says in the head's price column that its prices stand still, as the header of Trade does.
    private func markingFrozen(_ column: PeekHeadQuoteColumnViewModel, quote: Quote, of symbol: String) -> PeekHeadQuoteColumnViewModel {
        if clock.isLive, let why = priceReasons[symbol] { return saying(why, in: column, quote: quote) }
        if clock.isLive, !isDisconnected, quote.isHaltedNow {
            var halted = column
            halted.isHalted = true
            halted.sessionLabel = localizer.string("trade.halted")
            halted.sessionTooltip = localizer.haltedHelp(symbol)
            return halted
        }
        if clock.isLive, !isDisconnected, quote.hasPrice, quote.feedKind.isDelayed || lateCandles.contains(symbol), !quote.feedKind.isFrozen {
            var delayed = column
            delayed.isFrozen = true
            delayed.sessionLabel = localizer.string("phrase.delayed")
            delayed.sessionTooltip = localizer.string("options.help.delayed")
            delayed.timeText = ""
            return delayed
        }
        // Beside a dash that never was a price nothing is frozen.
        guard clock.isLive, quote.hasPrice || (isDisconnected && lostText != nil), isDisconnected || quote.feedKind.isFrozen else { return column }
        var column = column
        column.isFrozen = true
        column.sessionLabel = localizer.string("common.frozen")
        column.sessionTooltip = localizer.string(
            isDisconnected && lostText != nil ? (areServersAway ? "trade.serversAwayTip" : "trade.frozenTip") : "common.frozenHelp"
        )
        if !isDisconnected || lostText == nil, let standing = quote.standstill {
            column.sessionTooltip = localizer.standingHelp(standing, now: clock.timestamp)
        }
        // The time of the price and not of now: it has stood still since then.
        if isDisconnected, let lostText {
            column.timeText = lostText
        } else if let since = quote.standstill?.since {
            column.timeText = localizer.standingTime(since, now: clock.timestamp)
        } else if !isDisconnected {
            column.timeText = ""
        }
        return column
    }

    /// The reason takes the place of the session, under the price; where no price stands, also that of the two dashes beside it.
    private func saying(_ why: PriceReason, in column: PeekHeadQuoteColumnViewModel, quote: Quote) -> PeekHeadQuoteColumnViewModel {
        var column = column
        column.isFrozen = true
        column.sessionLabel = localizer.words(why)
        column.sessionTooltip = localizer.sentence(why, now: present.now)
        if !quote.hasPrice {
            column.bidAskOrReplayText = ""
            column.timeText = ""
        }
        return column
    }

    /// The whole order in the user's words, long or short as Settings says.
    func orderSentence(_ order: Order, quote: Quote?, schedule: SessionSchedule) -> String {
        TradingPhrases(localizer: localizer, now: clock.timestamp)
            .sentence(for: order, quote: quote, schedule: schedule, now: clock.timestamp, wording: orderWording)
    }

    func makeTitleBar(
        glyphName: String,
        glyphTone: PeekSemanticTone = .plain,
        title: String,
        kindLabel: String,
        hasOpenButton: Bool = true,
        openTooltip: String
    ) -> PeekTitleBarViewModel {
        let dragTip = isDocked
            ? localizer.string("peek.bar.dragToFloatTip")
            : localizer.string("peek.bar.doubleClickToDockTip")
        let localizedKind = localizer.language == .english ? kindLabel : translatePeekTerm(kindLabel)
        return PeekTitleBarViewModel(
            glyphName: glyphName,
            glyphTone: glyphTone,
            title: title,
            kindLabel: localizedKind,
            hasOpenButton: hasOpenButton,
            openTooltip: openTooltip,
            dragTooltip: dragTip
        )
    }

    func makeHead(
        eyebrowBold: String,
        eyebrowMuted: String,
        answerValue: String,
        answerTone: PeekSemanticTone,
        answerWord: String,
        answerWordTone: PeekSemanticTone = .muted,
        pillText: String?,
        pillTone: PeekSemanticTone = .plain,
        sentence: String,
        rightColumnMode: PeekHeadRightColumnMode,
        quotedSymbol: String?,
        isMutedAName: Bool = false,
        isSentenceWorded: Bool = false
    ) -> PeekHeadViewModel {
        let resolvedMode: PeekHeadRightColumnMode = (quotedSymbol == nil && rightColumnMode != .none)
            ? .none
            : rightColumnMode
        let isIndexSymbol = quotedSymbol.map { instrument(Self.normalized($0))?.kind == .index } ?? false
        let localizedSessionLabel = localizer.language == .english
            ? clock.sessionLabel
            : phraseBook.sessionName(clock.session)

        let quoteColumn: PeekHeadQuoteColumnViewModel?
        if let qSym = quotedSymbol, resolvedMode != .none {
            let norm = Self.normalized(qSym)
            let q = quote(forSymbol: norm)
            let dp = PeekStageBuilder.priceDecimals(forPrice: q.shownPrice)
            let chg = q.change ?? .nan
            let chgTone = PeekSemanticTone.directional(chg, inverse: Contract.risesWithFear(norm))
            let column: PeekHeadQuoteColumnViewModel

            let shownClockTime = localizer.formattedTime(of: clock.timestamp, relativeTo: clock.tradeDate)
            if resolvedMode == .quote {
                let baText = clock.isLive
                    ? "\(KeelFormat.price(q.bid)) \u{00D7} \(KeelFormat.price(q.ask))"
                    : (localizer.language == .english
                        ? "Replay \(shownClockTime)"
                        : localizer.format("replay.replayingDate", shownClockTime))
                let sizesText = "\(KeelFormat.integer(q.bidSize)) \u{00D7} \(KeelFormat.integer(q.askSize))"
                column = PeekHeadQuoteColumnViewModel(
                    symbol: norm,
                    hasSymbolPrefix: norm != eyebrowBold,
                    lastText: KeelFormat.price(q.shownPrice),
                    changeText: localizer.closeInPlaceOfChange(q) ?? PeekStageBuilder.changeText(q, decimals: dp),
                    changeTone: chgTone,
                    changeColorRole: chgTone.colorRole(riseAndFall: riseAndFall),
                    bidAskOrReplayText: baText,
                    sizesText: sizesText,
                    sideRows: [],
                    sessionLabel: localizedSessionLabel,
                    sessionTooltip: clock.sessionStatusText,
                    timeText: shownClockTime
                )
            } else {
                let sideRows: [PeekSideKeyValue]
                if isIndexSymbol {
                    sideRows = [
                        PeekSideKeyValue(
                            label: localizer.string("peek.word.regularRange"),
                            value: "\(KeelFormat.price(q.low)) \u{2013} \(KeelFormat.price(q.high))"
                        )
                    ]
                } else if !clock.isLive {
                    let localDay = localizer.clock.wallTime(of: clock.timestamp).date
                    let weekday = localizer.shortWeekday(localDay.weekday)
                    sideRows = [
                        PeekSideKeyValue(
                            label: localizer.string("peek.word.replayed"),
                            value: "\(weekday) \(localizer.formattedTime(of: clock.timestamp))"
                        )
                    ]
                } else {
                    sideRows = [
                        PeekSideKeyValue(
                            label: localizer.language == .english ? "Bid \u{00D7} ask" : localizer.string("trade.bidAskLabel"),
                            value: "\(KeelFormat.price(q.bid)) \u{00D7} \(KeelFormat.price(q.ask))"
                        ),
                        PeekSideKeyValue(
                            label: localizer.string("portfolio.col.volume"),
                            value: KeelFormat.volume(q.volume)
                        )
                    ]
                }
                column = PeekHeadQuoteColumnViewModel(
                    symbol: norm,
                    hasSymbolPrefix: false,
                    lastText: "",
                    changeText: "",
                    changeTone: .plain,
                    changeColorRole: .neutral,
                    bidAskOrReplayText: "",
                    sizesText: "",
                    sideRows: sideRows,
                    sessionLabel: localizedSessionLabel,
                    sessionTooltip: clock.sessionStatusText,
                    timeText: shownClockTime
                )
            }
            quoteColumn = markingFrozen(column, quote: q, of: norm)
        } else {
            quoteColumn = nil
        }

        let budget: Double
        switch resolvedMode {
        case .none:
            budget = PeekPanelMetrics.answerWidthBudgetFullWidth
        case .quote:
            budget = PeekPanelMetrics.answerWidthBudgetBesideQuote
        case .side:
            budget = isIndexSymbol
                ? PeekPanelMetrics.answerWidthBudgetBesideIndexSide
                : PeekPanelMetrics.answerWidthBudgetBesideStockSide
        }

        let localizedWord = localizer.language == .english ? answerWord : translatePeekTerm(answerWord)
        let localizedPill = pillText.map { localizer.language == .english ? $0 : translatePeekTerm($0) }

        // Answer-line pixel width estimate for the 30 pt Menlo/system answer, 13 pt word, and 12 pt pill (`TEXT-SIZES.md` §3).
        let figW = PeekStageBuilder.isNumericAnswer(answerValue)
            ? PeekStageBuilder.measuredFiguresWidth(answerValue, size: 30.0, bold: true)
            : PeekStageBuilder.measuredSystemTextWidth(answerValue, size: 30.0, bold: true)
        let wordW = localizedWord.isEmpty
            ? 0.0
            : (8.0 + PeekStageBuilder.measuredSystemTextWidth(localizedWord, size: 13.0, bold: false))
        let trimmedPill = localizedPill?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedPill = (trimmedPill?.isEmpty == false) ? trimmedPill : nil
        let pillW = resolvedPill.map { pill -> Double in
            let textW = PeekStageBuilder.isFigureText(pill)
                ? PeekStageBuilder.measuredFiguresWidth(pill, size: 12.0, bold: true)
                : PeekStageBuilder.measuredSystemTextWidth(pill, size: 12.0, bold: true)
            return 8.0 + ceil(textW + 14.0)
        } ?? 0.0
        let estimatedWidth = ((figW + wordW + pillW) * 10.0).rounded() / 10.0

        return PeekHeadViewModel(
            eyebrowBold: eyebrowBold,
            eyebrowMuted: eyebrowMuted,
            answerValue: answerValue,
            answerTone: answerTone,
            answerColorRole: answerTone.colorRole(riseAndFall: riseAndFall),
            answerWord: localizedWord,
            answerWordTone: answerWordTone,
            answerWordColorRole: answerWordTone.colorRole(riseAndFall: riseAndFall),
            pillText: resolvedPill,
            pillTone: pillTone,
            pillColorRole: pillTone.colorRole(riseAndFall: riseAndFall),
            sentence: headSentence(sentence, symbol: quotedSymbol),
            rightColumnMode: resolvedMode,
            quoteColumn: quoteColumn,
            answerPixelBudget: budget,
            estimatedAnswerPixelWidth: estimatedWidth,
            isMutedAName: isMutedAName,
            isSentenceWorded: isSentenceWorded
        )
    }

    /// The sentence of the head. A half-empty one is not shown: IB's refusal stands in its place, or that the data is on its way.
    private func headSentence(_ sentence: String, symbol rawSymbol: String?) -> String {
        guard let rawSymbol else { return sentence }
        let symbol = Self.normalized(rawSymbol)
        // What is known of the position stays; why no price comes stands under the price.
        if priceReasons[symbol] == nil, let error = market.refusal(symbol) { return localizer.refusalSentence(error, now: present.now) }
        guard sentence.contains(KeelFormat.emDash) else { return sentence }
        if priceReasons[symbol] != nil { return "" }
        return clock.isLive && market.quote(symbol).isWaiting ? localizer.string("peek.waitingMarket") : ""
    }

    func makeTabRow(
        tabs: [PeekTabId],
        chartTabs: [PeekTabId],
        rangeMode: PeekRightSegmentControlKind
    ) -> PeekTabRowViewModel {
        // `PANEL.md` v2.3 #11: If the kind does not carry `preferredTab`, fall back to its first tab (`Overview`)
        // so `isRightControlHiddenKeepingPlace` evaluates against the resolved tab and never hides the range control on Overview.
        let resolvedActive: PeekTabId
        if tabs.isEmpty {
            resolvedActive = .overview
        } else if tabs.contains(preferredTab) {
            resolvedActive = preferredTab
        } else {
            resolvedActive = tabs[0]
        }

        let tabItems: [PeekTabItemViewModel] = tabs.map { tabId in
            PeekTabItemViewModel(
                id: tabId,
                title: tabId.localizedTitle(using: localizer),
                isSelected: tabId == resolvedActive
            )
        }

        let hasRightControl = (rangeMode != .none)
        let rightLabel: String
        let segments: [PeekRightSegmentItemViewModel]
        switch rangeMode {
        case .none:
            rightLabel = ""
            segments = []
        case .chartRange(let selected):
            rightLabel = localizer.string("peek.range.accessibilityLabel")
            let all = PeekChartRange.allCases
            segments = all.enumerated().map { idx, item in
                PeekRightSegmentItemViewModel(
                    id: item.rawValue,
                    title: item.rawValue,
                    tooltip: item.tooltip(using: localizer),
                    isSelected: item == selected,
                    tooltipAlignment: idx == all.count - 1 ? .trailing : .center
                )
            }
        case .contractPicture(let selected):
            rightLabel = localizer.string("peek.picture.accessibilityLabel")
            let all = PeekContractPictureMode.allCases
            segments = all.enumerated().map { idx, item in
                PeekRightSegmentItemViewModel(
                    id: item.rawValue,
                    title: item.localizedTitle(using: localizer),
                    tooltip: item.tooltip(using: localizer),
                    isSelected: item == selected,
                    tooltipAlignment: idx == all.count - 1 ? .trailing : .center
                )
            }
        }

        let hideRightKeepingPlace = hasRightControl && !chartTabs.contains(resolvedActive)

        return PeekTabRowViewModel(
            isVisible: !tabs.isEmpty || hasRightControl,
            hasMultipleTabs: tabs.count > 1,
            activeTab: resolvedActive,
            tabs: tabItems,
            rightControlKind: rangeMode,
            rightControlAccessibilityLabel: rightLabel,
            isRightControlHiddenKeepingPlace: hideRightKeepingPlace,
            rightSegments: segments
        )
    }

    func makeCommandBar(
        buttons rawButtons: [PeekCommandButtonViewModel],
        moreItems rawMore: [PeekMoreMenuItemViewModel]
    ) -> PeekCommandBarViewModel {
        let cappedButtons = Array(rawButtons.prefix(4)).map { btn -> PeekCommandButtonViewModel in
            let avail = btn.isEnabled ? evaluateCommandAvailability(btn.action) : (allowed: false, reason: btn.disabledReason)
            let resolvedTitle = localizer.language == .english
                ? btn.title
                : localizedCommandTitle(for: btn.action, englishTitle: btn.title)
            return PeekCommandButtonViewModel(
                id: btn.id,
                title: resolvedTitle,
                keyCap: btn.keyCap,
                tooltip: avail.allowed ? btn.tooltip : (avail.reason ?? btn.tooltip),
                tooltipAlignment: btn.tooltipAlignment,
                action: btn.action,
                isEnabled: avail.allowed,
                disabledReason: avail.reason
            )
        }
        let evaluatedMore = rawMore.map { item -> PeekMoreMenuItemViewModel in
            let avail = evaluateCommandAvailability(item.action)
            let resolvedTitle = localizer.language == .english
                ? item.title
                : localizedCommandTitle(for: item.action, englishTitle: item.title)
            return PeekMoreMenuItemViewModel(
                id: item.id,
                title: resolvedTitle,
                action: item.action,
                isEnabled: avail.allowed,
                disabledReason: avail.reason
            )
        }
        let hasMore = !evaluatedMore.isEmpty
        let moreTip = localizer.list(evaluatedMore.map(\.title))
        return PeekCommandBarViewModel(
            buttons: cappedButtons,
            hasMoreButton: hasMore,
            isMoreMenuOpen: isMoreMenuOpen && hasMore,
            moreTooltip: moreTip,
            moreItems: evaluatedMore
        )
    }

    var phrases: TradingPhrases { TradingPhrases(localizer: localizer, now: clock.timestamp) }
    private var wording: PeekWording { PeekWording(localizer: localizer, now: clock.timestamp) }

    func translatePeekTerm(_ english: String) -> String {
        switch english {
        case "Position": return localizer.string("peek.kind.position")
        case "Order": return localizer.string("peek.kind.order")
        case "Fill": return localizer.string("peek.kind.fill")
        case "Cancelled": return localizer.string("peek.kind.cancelled")
        case "Option": return localizer.string("peek.kind.contract")
        case "Notification": return localizer.string("peek.kind.notification")
        case "Trading day": return localizer.string("peek.kind.tradingDay")
        case "Index": return localizer.string("peek.kind.index")
        case "Positions": return localizer.string("peek.kind.positions")
        case "Stock": return localizer.string("watchlist.kind.stock")
        case "Held": return localizer.string("peek.word.held")
        case "Short": return localizer.string("peek.word.short")
        case "unrealized": return localizer.string("peek.word.unrealized")
        case "day P&L": return localizer.string("peek.word.dayPnL")
        case "bought": return localizer.string("portfolio.bought").lowercased()
        case "sold": return localizer.string("portfolio.sold").lowercased()
        case "Last": return localizer.string("shell.col.last")
        case "Avg cost": return localizer.string("portfolio.col.avgCost")
        case "Prev. close": return localizer.string("peek.word.prevClose")
        case "Previous close": return localizer.string("peek.word.previousClose")
        case "change counts from here": return localizer.string("peek.word.changeCountsHere")
        case "Alert": return localizer.string("tradeDetail.activity.alert")
        case "Day P&L": return localizer.string("portfolio.col.dayPnL")
        case "Unrealized": return localizer.string("portfolio.col.unrealized")
        case "Market value": return localizer.string("portfolio.col.marketValue")
        case "Cost basis": return localizer.string("portfolio.col.costBasis")
        case "Share of net liq.", "% Net liq": return localizer.string("portfolio.col.percentNetLiq")
        case "Day range", "Regular range": return localizer.string("portfolio.col.dayRange")
        case "52-week range", "52-wk range": return localizer.string("tradeDetail.fact.52wkRange")
        case "Volume": return localizer.string("portfolio.col.volume")
        case "Time in force", "TIF": return localizer.string("portfolio.col.tif")
        case "Hours", "Trading hours": return localizer.string("portfolio.col.hours")
        case "State", "Status": return localizer.string("portfolio.col.state")
        case "Commission": return localizer.string("portfolio.col.commission")
        case "Realized P&L": return localizer.string("portfolio.col.realizedPnL")
        case "Session and venue", "Session": return localizer.string("portfolio.col.sessionAndVenue")
        case "Reason": return localizer.string("portfolio.col.reason")
        case "Quantity", "Qty": return localizer.string("portfolio.modify.quantity")
        case "Price": return localizer.string("portfolio.colGroup.price")
        case "P&L": return localizer.string("portfolio.colGroup.pnl")
        case "Risk": return localizer.string("portfolio.colGroup.risk")
        case "Contract": return localizer.string("tradeDetail.factSection.contract")
        case "Volatility": return localizer.string("tradeDetail.factSection.volatility")
        case "Events": return localizer.string("tradeDetail.factSection.events")
        case "Short selling": return localizer.string("tradeDetail.factSection.short")
        case "Listing": return localizer.string("tradeDetail.factSection.listing")
        case "Symbol": return localizer.string("portfolio.col.symbol")
        default: return wording.text(english)
        }
    }

    private func localizedCommandTitle(for action: PeekCommandAction, englishTitle: String) -> String {
        let ownTitle = translatePeekTerm(englishTitle)
        guard ownTitle == englishTitle else { return ownTitle }
        switch action {
        case .addToPosition: return localizer.string("portfolio.action.addEllipsis")
        case .reducePosition: return localizer.string("portfolio.action.reduceEllipsis")
        case .closePositionReview: return localizer.string("portfolio.action.close")
        case .openOptionChain: return localizer.string("watchlist.optionChain")
        case .addProtectiveStop: return localizer.string("portfolio.col.stop")
        case .modifyOrder: return localizer.string("portfolio.action.modify")
        case .cancelOrder: return localizer.string("tradeDetail.cancelOrder")
        case .openAlertWindow: return localizer.string("watchlist.addAlertEllipsis")
        case .buySymbol: return localizer.string("watchlist.buyEllipsis")
        case .sellSymbol: return localizer.string("watchlist.sellEllipsis")
        case .openSymbolOnTrade(let sym): return localizer.format("portfolio.menu.openSymbolOnTrade", sym)
        case .replayMoment: return localizer.string("portfolio.action.replayThisMoment")
        case .buyOrSellFillAgain, .placeCancelledAgain: return localizer.string("portfolio.menu.placeAgain")
        case .showOrderInPortfolio: return localizer.string("portfolio.tab.orders")
        case .showCancelledInPortfolio: return localizer.string("portfolio.tab.cancelled")
        case .toggleNotificationRead(_, let markAsRead):
            return localizer.string(markAsRead ? "tradeDetail.markRead" : "tradeDetail.markUnread")
        case .openPositionsAsCharts: return localizer.string("watchlist.openInCharts")
        case .editAlert: return localizer.string("notifications.alerts.edit")
        case .toggleAlertEnabled(_, let isEnabled): return localizer.string(isEnabled ? "peek.alert.resume" : "peek.alert.pause")
        case .deleteAlert: return localizer.string("peek.alert.delete")
        case .showSymbolInPeek: return localizer.string("peek.alert.showSymbol")
        case .openPortfolio: return localizer.string("page.portfolio")
        case .addOptionToStrategy, .notificationPrimary, .markNotificationHandled, .deleteNotification:
            return translatePeekTerm(englishTitle)
        }
    }

    func localizedPayload(_ payload: PeekKindPayload) -> PeekKindPayload {
        let complete = payload.withoutHalfEmptyTexts()
        guard localizer.language != .english || !localizer.clock.isDefault, !complete.isWorded else { return complete }
        return wording.payload(complete)
    }

    private func evaluateCommandAvailability(_ action: PeekCommandAction) -> (allowed: Bool, reason: String?) {
        switch action {
        case .addToPosition(let sym, _),
             .reducePosition(let sym, _, _),
             .addProtectiveStop(let sym, _, _, _),
             .buySymbol(let sym, _),
             .sellSymbol(let sym, _),
             .placeCancelledAgain(_, let sym):
            if instrument(Self.normalized(sym))?.kind == .index {
                return (false, "An index cannot be traded. Trade its ETF.")
            }
            return tradeGate.isAllowed ? (true, nil) : (false, tradeGate.reason)
        case .buyOrSellFillAgain(_, _, _, let optContract):
            if optContract != nil {
                // Option fill "Buy/Sell Again…" opens the Option Chain (`Q-Peek.src.html` line 562), which is allowed anytime.
                return (true, nil)
            }
            return tradeGate.isAllowed ? (true, nil) : (false, tradeGate.reason)
        case .closePositionReview:
            return tradeGate.isAllowed ? (true, nil) : (false, tradeGate.reason)
        case .modifyOrder(let orderId), .cancelOrder(let orderId):
            guard tradeGate.isAllowed else {
                return (false, tradeGate.reason)
            }
            guard let ord = openOrders.first(where: { $0.id == orderId }) else {
                return (false, "This order is no longer working.")
            }
            if !ord.status.isWorking {
                return (false, "This order is no longer working.")
            }
            if ord.status == .pendingCancel || ord.status == .preCancelled {
                return (false, phraseBook.cancelling)
            }
            if !ord.isPlacedByKeel(clientId: ownClientId) {
                return (false, phraseBook.outsideKeel)
            }
            if OrderWaitingReason.hasChildHold(ord.whyHeld) {
                return (false, phraseBook.heldAtIB)
            }
            if case .modifyOrder = action, ord.isCombo {
                return (false, "Cancel it and place a new one to change it.")
            }
            return (true, nil)
        case .addOptionToStrategy:
            return tradeGate.isAllowed ? (true, nil) : (false, tradeGate.reason)
        case .openOptionChain,
             .openAlertWindow,
             .openSymbolOnTrade,
             .replayMoment,
             .showOrderInPortfolio,
             .showCancelledInPortfolio,
             .notificationPrimary,
             .toggleNotificationRead,
             .markNotificationHandled,
             .deleteNotification,
             .openPositionsAsCharts,
             .editAlert,
             .toggleAlertEnabled,
             .deleteAlert,
             .showSymbolInPeek,
             .openPortfolio:
            return (true, nil)
        }
    }
}

// MARK: - Docked & Floating Geometry, Fitted `Positions` Table, & Workspace State (`PANEL.md` R1–R2)

/// 2D point in window coordinates for floating Peek placement (`PANEL.md` R2).
public struct PeekPanelPoint: Sendable, Hashable, Codable {
    public let x: Double
    public let y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// Focused contract coordinate when `Open Chain` or `Return` jumps from Kind 2 / Kind 7 / Kind 8 to the Option Chain (`Q-Peek.src.html` `PK.chainAt`).
public struct PeekOptionChainCursorFocus: Sendable, Hashable, Codable {
    public let underlyingSymbol: String
    public let expiryCode: String
    public let strike: Double
    public let right: OptionRight
    public let focusAskSide: Bool
    /// The chain also puts the contract into the strategy beside it.
    public let addsLeg: Bool
    /// Tells an adjusted contract from the standard one at the same strike (`A93`).
    public let tradingClass: String?

    public init(
        underlyingSymbol: String,
        expiryCode: String,
        strike: Double,
        right: OptionRight,
        focusAskSide: Bool,
        addsLeg: Bool = false,
        tradingClass: String? = nil
    ) {
        self.tradingClass = tradingClass
        self.underlyingSymbol = underlyingSymbol
        self.expiryCode = expiryCode
        self.strike = strike
        self.right = right
        self.focusAskSide = focusAskSide
        self.addsLeg = addsLeg
    }
}

/// Fitted column selection for `Portfolio › Positions` (`List`) beside the docked 520 pt Peek panel (`PANEL.md` R1, `Q-Peek.src.html` `PK.fitPos`).
///
/// Chooses columns by importance (`Symbol`, `Qty`, `Last`, `Unrealized`, then `Day P&L`, `Avg cost`, `Market value`, `% Net liq`, and any remaining user columns that fit)
/// while keeping the user's column order, disabling resize grips, and eliminating horizontal scroll.
public struct PeekFittedPositionsTableSpec: Sendable, Hashable, Codable {
    public let availableTableWidth: Double
    public let fittedColumns: [PortfolioColumnId]
    public let columnWidthsById: [PortfolioColumnId: Double]
    public let hasDedicatedRowActionsColumn: Bool
    public let rowActionsColumnWidth: Double
    public let trimsUnrealizedPercentage: Bool
    public var hasResizeGrips: Bool { false }

    public static func fit(
        layout: PortfolioColumnLayout,
        availableTableWidth: Double,
        isTight: Bool,
        isWhatIfOpen: Bool
    ) -> PeekFittedPositionsTableSpec {
        let compactWidths: [PortfolioColumnId: Double] = [
            .symbol: 150.0,
            .quantity: 63.0,
            .last: 63.0,
            .dayPnL: 88.0,
            .averageCost: 70.0,
            .dilutedCost: 100.0,
            .marketValue: 102.0,
            .percentOfNetLiq: 68.0,
            .unrealized: 146.0
        ]
        let visible = layout.visibleColumns
        func width(of col: PortfolioColumnId, trimmedUnrealized: Bool) -> Double {
            if col == .unrealized && trimmedUnrealized {
                return 104.0
            }
            if let cw = compactWidths[col] {
                return cw
            }
            return max(col.defaultWidth, layout.width(for: col))
        }

        let corePriority: [PortfolioColumnId] = [.symbol, .quantity, .last, .unrealized]
            .filter { visible.contains($0) }
        // Optional column give-way order (`TEXT-SIZES.md` §6): Earnings first, then % of net liq, then Value; Diluted cost last.
        let additionalPriority: [PortfolioColumnId] = (
            [.dayPnL, .averageCost, .dilutedCost, .marketValue, .percentOfNetLiq] + visible
        )

        let dedicatedActions = !isTight && !isWhatIfOpen
        let actionsWidth: Double = dedicatedActions ? 198.0 : 0.0

        var kept = Set(corePriority)
        var used = corePriority.reduce(0.0) { $0 + width(of: $1, trimmedUnrealized: false) }
        let trimUnrealized = !isWhatIfOpen && kept.contains(.unrealized) && (used > availableTableWidth)
        if trimUnrealized {
            used -= (146.0 - 104.0)
        }

        for col in additionalPriority where !kept.contains(col) && visible.contains(col) {
            let w = width(of: col, trimmedUnrealized: trimUnrealized)
            if used + w + actionsWidth <= availableTableWidth {
                kept.insert(col)
                used += w
            }
        }

        let orderedKept = visible.filter { kept.contains($0) }
        var widthsMap: [PortfolioColumnId: Double] = [:]
        for col in orderedKept {
            widthsMap[col] = width(of: col, trimmedUnrealized: trimUnrealized)
        }

        return PeekFittedPositionsTableSpec(
            availableTableWidth: availableTableWidth,
            fittedColumns: orderedKept,
            columnWidthsById: widthsMap,
            hasDedicatedRowActionsColumn: dedicatedActions,
            rowActionsColumnWidth: actionsWidth,
            trimsUnrealizedPercentage: trimUnrealized
        )
    }
}

/// Complete window-coordinate geometry for the Peek panel and the adjacent content area (`PANEL.md` R1–R2, `Q-Peek.src.html` `PK.lay` & `PK.place`).
public struct PeekLayoutGeometry: Sendable, Hashable, Codable {
    public static let defaultWindowWidth: Double = 1_440.0
    public static let defaultWindowHeight: Double = 876.0
    public static let defaultSidebarWidth: Double = Double(WatchlistColumnLayout.defaultSidebarWidth)
    public static let toolbarHeight: Double = 52.0
    public static let dragThresholdPoints: Double = 3.0

    public let windowWidth: Double
    public let windowHeight: Double
    public let sidebarWidth: Double
    public let isOpen: Bool
    public let isDocked: Bool
    public let isFloating: Bool
    public let dockedReservationWidth: Double
    public let usableContentWidth: Double
    public let tableAvailableWidth: Double
    public let isTightDockedTable: Bool
    public let galleryColumnCount: Int
    public let chartsGridDockedToolbarAllowance: Double
    public let contentRect: OverlayAnchorRect
    public let panelRect: OverlayAnchorRect
    public let fittedPositionsTable: PeekFittedPositionsTableSpec?

    /// Verifies `PANEL.md` R1: while docked at its home slot, the panel never overlaps the content column.
    public var overlapsContentWhileDocked: Bool {
        guard isOpen && isDocked else { return false }
        let left = max(contentRect.x, panelRect.x)
        let right = min(contentRect.x + contentRect.width, panelRect.x + panelRect.width)
        return right - left > 1e-6
    }

    public static func clampFloatingOrigin(
        _ point: PeekPanelPoint,
        windowWidth: Double = defaultWindowWidth,
        windowHeight: Double = defaultWindowHeight
    ) -> PeekPanelPoint {
        let maxX = max(8.0, windowWidth - PeekPanelMetrics.panelWidth - 8.0)
        // In a window that is too low for the whole panel it stays at the top and gets lower.
        let maxY = max(58.0, windowHeight - PeekPanelMetrics.referenceHeightWithFoot - 8.0)
        return PeekPanelPoint(
            x: min(max(point.x, 8.0), maxX),
            y: min(max(point.y, 58.0), maxY)
        )
    }

    public static func compute(
        isOpen: Bool,
        floatingOrigin: PeekPanelPoint?,
        panelHeight: Double,
        windowWidth: Double = defaultWindowWidth,
        windowHeight: Double = defaultWindowHeight,
        isSidebarVisible: Bool,
        page: WorkspacePageId,
        displayMode: WorkspaceDisplayMode?,
        portfolioTab: PortfolioTabId,
        columnLayout: PortfolioColumnLayout,
        isWhatIfOpen: Bool
    ) -> PeekLayoutGeometry {
        let safeW = max(960.0, windowWidth)
        let safeH = max(480.0, windowHeight)
        let sw = isSidebarVisible ? defaultSidebarWidth : 0.0
        let contentPaneW = safeW - sw
        let isFloating = isOpen && (floatingOrigin != nil)
        let isDocked = isOpen && !isFloating
        // A225 Part 2: Docked preview covers the page directly without narrowing or re-laying out the page underneath.
        let dockedReserve = 0.0
        let usableW = max(320.0, contentPaneW)
        let tableW = max(260.0, usableW - 2.0 * PeekPanelMetrics.dockedGutter - 8.0)
        let isTight = false

        let innerW = min(1_200.0, usableW - 2.0 * PeekPanelMetrics.dockedGutter)
        let galleryCols = max(1, Int(floor((innerW - 4.0 + 14.0) / (226.0 + 14.0))))
        let gridAllowance = 0.0

        let contentRect = OverlayAnchorRect(
            x: sw,
            y: toolbarHeight,
            width: usableW,
            height: safeH - toolbarHeight
        )

        let top = isDocked ? toolbarHeight + PeekPanelMetrics.dockedGutter : 58.0
        let clampedPanelH = min(PeekPanelMetrics.maxPanelHeight, panelHeight, safeH - top - 8.0)
        let panelRect: OverlayAnchorRect
        if isDocked {
            panelRect = OverlayAnchorRect(
                x: safeW - PeekPanelMetrics.panelWidth - PeekPanelMetrics.dockedGutter,
                y: toolbarHeight + PeekPanelMetrics.dockedGutter,
                width: PeekPanelMetrics.panelWidth,
                height: clampedPanelH
            )
        } else {
            let fallback = PeekPanelPoint(
                x: safeW - PeekPanelMetrics.panelWidth - PeekPanelMetrics.dockedGutter,
                y: toolbarHeight + PeekPanelMetrics.dockedGutter
            )
            let clamped = clampFloatingOrigin(floatingOrigin ?? fallback, windowWidth: safeW, windowHeight: safeH)
            panelRect = OverlayAnchorRect(
                x: clamped.x,
                y: clamped.y,
                width: PeekPanelMetrics.panelWidth,
                height: clampedPanelH
            )
        }

        let fittedPos: PeekFittedPositionsTableSpec? = nil

        return PeekLayoutGeometry(
            windowWidth: safeW,
            windowHeight: safeH,
            sidebarWidth: sw,
            isOpen: isOpen,
            isDocked: isDocked,
            isFloating: isFloating,
            dockedReservationWidth: dockedReserve,
            usableContentWidth: usableW,
            tableAvailableWidth: tableW,
            isTightDockedTable: isTight,
            galleryColumnCount: galleryCols,
            chartsGridDockedToolbarAllowance: gridAllowance,
            contentRect: contentRect,
            panelRect: panelRect,
            fittedPositionsTable: fittedPos
        )
    }
}

/// Mutable state slice for the Space Quick Look (`Peek`) preview panel (`KeelStore.peekState`).
public struct PeekWorkspaceState: Sendable, Hashable, Codable {
    public var preferredTab: PeekTabId
    public var selectedRange: PeekChartRange
    public var contractPictureMode: PeekContractPictureMode
    public var floatingOrigin: PeekPanelPoint?
    public var previewedOptionContract: Contract?
    /// `previewedOptionContract` is the one under the cursor of the option chain.
    var isPreviewOfChain = false
    public var focusedChainCursor: PeekOptionChainCursorFocus?
    public var multiSelectionAnchorId: String?
    public var isFirstUseHintDismissed: Bool
    public var sessionOrderPlacedAtById: [String: Date]
    public var dragSessionStartOrigin: PeekPanelPoint?
    /// Bid and ask at the moment of the fills that were looked at.
    var fillQuotes: [String: BidAskSnapshot] = [:]
    /// The fill whose quote was asked for last, as long as its details are open: IB is asked once each time somebody looks.
    public internal(set) var fillQuoteAskedFor: String?
    /// What the panel gave back to the hub, by kind and contract.
    var returnedReadings: [String: PeekReturnedReading] = [:]
    /// Candle length chosen in the Alert preview (`A164`); held while Keel is open and changes no other chart.
    public var alertPreviewChartIntervalId: String = "5m"
    /// Selection kept for an open preview after a page or tab switch clears a table row selection (`A225`),
    /// so the open Space preview stays open with the same symbol and no row is selected on the new page or tab.
    var pinnedPreviewSelection: WorkspaceSelection? = nil
    /// Currently opened headline text inside Peek's `News` tab (`PANEL.md` §4, `A239`).
    public var openNewsArticle: PeekOpenNewsArticleState? = nil

    private enum CodingKeys: String, CodingKey {
        case preferredTab
        case selectedRange
        case contractPictureMode
        case floatingOrigin
        case previewedOptionContract
        case isPreviewOfChain
        case focusedChainCursor
        case multiSelectionAnchorId
        case isFirstUseHintDismissed
        case sessionOrderPlacedAtById
        case dragSessionStartOrigin
        case fillQuotes
        case fillQuoteAskedFor
        case returnedReadings
        case alertPreviewChartIntervalId
        case openNewsArticle
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        preferredTab = try c.decodeIfPresent(PeekTabId.self, forKey: .preferredTab) ?? .overview
        selectedRange = try c.decodeIfPresent(PeekChartRange.self, forKey: .selectedRange) ?? .oneDay
        contractPictureMode = try c.decodeIfPresent(PeekContractPictureMode.self, forKey: .contractPictureMode) ?? .payoff
        floatingOrigin = try c.decodeIfPresent(PeekPanelPoint.self, forKey: .floatingOrigin)
        previewedOptionContract = try c.decodeIfPresent(Contract.self, forKey: .previewedOptionContract)
        isPreviewOfChain = try c.decodeIfPresent(Bool.self, forKey: .isPreviewOfChain) ?? false
        focusedChainCursor = try c.decodeIfPresent(PeekOptionChainCursorFocus.self, forKey: .focusedChainCursor)
        multiSelectionAnchorId = try c.decodeIfPresent(String.self, forKey: .multiSelectionAnchorId)
        isFirstUseHintDismissed = try c.decodeIfPresent(Bool.self, forKey: .isFirstUseHintDismissed) ?? false
        sessionOrderPlacedAtById = try c.decodeIfPresent([String: Date].self, forKey: .sessionOrderPlacedAtById) ?? [:]
        dragSessionStartOrigin = try c.decodeIfPresent(PeekPanelPoint.self, forKey: .dragSessionStartOrigin)
        fillQuotes = try c.decodeIfPresent([String: BidAskSnapshot].self, forKey: .fillQuotes) ?? [:]
        fillQuoteAskedFor = try c.decodeIfPresent(String.self, forKey: .fillQuoteAskedFor)
        returnedReadings = try c.decodeIfPresent([String: PeekReturnedReading].self, forKey: .returnedReadings) ?? [:]
        alertPreviewChartIntervalId = try c.decodeIfPresent(String.self, forKey: .alertPreviewChartIntervalId) ?? "5m"
        openNewsArticle = try c.decodeIfPresent(PeekOpenNewsArticleState.self, forKey: .openNewsArticle)
    }

    public init(
        preferredTab: PeekTabId = .overview,
        selectedRange: PeekChartRange = .oneDay,
        contractPictureMode: PeekContractPictureMode = .payoff,
        floatingOrigin: PeekPanelPoint? = nil,
        previewedOptionContract: Contract? = nil,
        focusedChainCursor: PeekOptionChainCursorFocus? = nil,
        multiSelectionAnchorId: String? = nil,
        isFirstUseHintDismissed: Bool = false,
        sessionOrderPlacedAtById: [String: Date] = [:],
        dragSessionStartOrigin: PeekPanelPoint? = nil,
        alertPreviewChartIntervalId: String = "5m"
    ) {
        self.preferredTab = preferredTab
        self.selectedRange = selectedRange
        self.contractPictureMode = contractPictureMode
        self.floatingOrigin = floatingOrigin
        self.previewedOptionContract = previewedOptionContract
        self.focusedChainCursor = focusedChainCursor
        self.multiSelectionAnchorId = multiSelectionAnchorId
        self.isFirstUseHintDismissed = isFirstUseHintDismissed
        self.sessionOrderPlacedAtById = sessionOrderPlacedAtById
        self.dragSessionStartOrigin = dragSessionStartOrigin
        self.alertPreviewChartIntervalId = alertPreviewChartIntervalId
    }
    /// True when only drag placement (`floatingOrigin` / `dragSessionStartOrigin`) differs (`A235`).
    internal func hasSameContent(as other: PeekWorkspaceState) -> Bool {
        preferredTab == other.preferredTab
            && selectedRange == other.selectedRange
            && contractPictureMode == other.contractPictureMode
            && previewedOptionContract == other.previewedOptionContract
            && isPreviewOfChain == other.isPreviewOfChain
            && focusedChainCursor == other.focusedChainCursor
            && multiSelectionAnchorId == other.multiSelectionAnchorId
            && isFirstUseHintDismissed == other.isFirstUseHintDismissed
            && sessionOrderPlacedAtById == other.sessionOrderPlacedAtById
            && fillQuotes == other.fillQuotes
            && fillQuoteAskedFor == other.fillQuoteAskedFor
            && returnedReadings == other.returnedReadings
            && alertPreviewChartIntervalId == other.alertPreviewChartIntervalId
            && pinnedPreviewSelection == other.pinnedPreviewSelection
            && openNewsArticle == other.openNewsArticle
    }
}

// MARK: - Resolved Target, `PeekPanelViewModel`, & Replay `"This Moment"` Card

/// Concrete entity currently previewed inside `PeekPanelViewModel` (`Q-Peek.src.html` `PK.peekOf`).
public enum PeekResolvedTarget: Sendable, Hashable, Codable {
    case stockPosition(id: String, symbol: String)
    case optionPosition(id: String, underlyingSymbol: String)
    case severalPositions(ids: [String], symbols: [String])
    case symbol(String)
    case index(String)
    case workingOrder(id: String, symbol: String)
    case fill(id: String, symbol: String)
    case cancelledOrder(id: String, symbol: String)
    case optionContract(Contract)
    case notification(id: String, chartSymbol: String)
    case tradingDay(TradeDate)
    /// A trade of an imported statement.
    case trade(RecordedTrade)
    /// An alert rule (`A164`), with `symbol == nil` for account alerts.
    case alert(id: String, symbol: String?)

    public var primarySymbol: String? {
        switch self {
        case .stockPosition(_, let sym),
             .optionPosition(_, let sym),
             .symbol(let sym),
             .index(let sym),
             .workingOrder(_, let sym),
             .fill(_, let sym),
             .cancelledOrder(_, let sym),
             .notification(_, let sym):
            return sym
        case .optionContract(let c):
            return c.symbol
        case .severalPositions(_, let syms):
            return syms.first
        case .trade(let trade):
            return trade.contract.symbol
        case .alert(_, let sym):
            return sym
        case .tradingDay:
            return nil
        }
    }
}

/// Complete, framework-free presentation model for the 520 pt Space Quick Look (`Peek`) panel across all 12 kinds (`PANEL.md` v2.3, `PLAN.md` T17, `A164`).
public struct PeekPanelViewModel: Sendable, Hashable, Codable {
    public let isOpen: Bool
    public let isDocked: Bool
    public let isFloating: Bool
    public let isLockedRedacted: Bool
    public let layout: PeekLayoutGeometry
    public let kind: PeekKind
    public let target: PeekResolvedTarget
    public let accessibilityLabel: String
    public let panelWidth: Double
    public let panelHeight: Double
    public let bodyHeight: Double
    public let activeTab: PeekTabId
    public let isOverviewVisible: Bool
    public let isBookVisible: Bool
    public let isNewsVisible: Bool
    public let isDetailsVisible: Bool
    public let usesScrollShadowOnActiveTab: Bool
    public let titleBar: PeekTitleBarViewModel
    public let head: PeekHeadViewModel
    public let tabRow: PeekTabRowViewModel
    public let stage: PeekStageViewModel
    public let optionTimeLeftStrip: PeekOptionTimeLeftStripViewModel?
    public let overviewFacts: [PeekFactRowViewModel]
    public let severalTable: PeekSeveralComparisonTableViewModel?
    public let bookTab: PeekBookTabViewModel?
    public let newsItems: [PeekNewsItemViewModel]
    public let newsSourceCaption: String?
    /// Open news article text displayed in place of the News headline list (`PANEL.md` §4, `A239`).
    public let openNewsArticle: TradeNewsArticleReaderViewModel?
    public let detailGroups: [PeekDetailGroupViewModel]
    public let commandBar: PeekCommandBarViewModel
    public let footer: PeekFooterViewModel
    public let openReturnAction: PeekCommandAction
    /// Alert preview body when `kind == .alert` (`A164`).
    public let alertPreview: PeekAlertPreviewViewModel?
    /// Something the open tab shows has neither arrived nor been refused.
    public let isWaitingForMarket: Bool

    /// Returns a copy with updated layout geometry and title-bar drag tooltip without rebuilding content (`A235`).
    internal func withPlacement(layout: PeekLayoutGeometry, dragTooltip: String) -> PeekPanelViewModel {
        let updatedTitleBar = titleBar.dragTooltip == dragTooltip
            ? titleBar
            : PeekTitleBarViewModel(
                glyphName: titleBar.glyphName,
                glyphTone: titleBar.glyphTone,
                title: titleBar.title,
                kindLabel: titleBar.kindLabel,
                hasOpenButton: titleBar.hasOpenButton,
                openTooltip: titleBar.openTooltip,
                dragTooltip: dragTooltip
            )
        return PeekPanelViewModel(
            isOpen: isOpen,
            isDocked: layout.isDocked,
            isFloating: layout.isFloating,
            isLockedRedacted: isLockedRedacted,
            layout: layout,
            kind: kind,
            target: target,
            accessibilityLabel: accessibilityLabel,
            panelWidth: panelWidth,
            panelHeight: panelHeight,
            bodyHeight: bodyHeight,
            activeTab: activeTab,
            isOverviewVisible: isOverviewVisible,
            isBookVisible: isBookVisible,
            isNewsVisible: isNewsVisible,
            isDetailsVisible: isDetailsVisible,
            usesScrollShadowOnActiveTab: usesScrollShadowOnActiveTab,
            titleBar: updatedTitleBar,
            head: head,
            tabRow: tabRow,
            stage: stage,
            optionTimeLeftStrip: optionTimeLeftStrip,
            overviewFacts: overviewFacts,
            severalTable: severalTable,
            bookTab: bookTab,
            newsItems: newsItems,
            newsSourceCaption: newsSourceCaption,
            openNewsArticle: openNewsArticle,
            detailGroups: detailGroups,
            commandBar: commandBar,
            footer: footer,
            openReturnAction: openReturnAction,
            alertPreview: alertPreview,
            isWaitingForMarket: isWaitingForMarket
        )
    }

    public init(
        isOpen: Bool,
        isDocked: Bool,
        isFloating: Bool,
        isLockedRedacted: Bool,
        layout: PeekLayoutGeometry,
        kind: PeekKind,
        target: PeekResolvedTarget,
        accessibilityLabel: String,
        panelWidth: Double,
        panelHeight: Double,
        bodyHeight: Double,
        activeTab: PeekTabId,
        isOverviewVisible: Bool,
        isBookVisible: Bool,
        isNewsVisible: Bool,
        isDetailsVisible: Bool,
        usesScrollShadowOnActiveTab: Bool,
        titleBar: PeekTitleBarViewModel,
        head: PeekHeadViewModel,
        tabRow: PeekTabRowViewModel,
        stage: PeekStageViewModel,
        optionTimeLeftStrip: PeekOptionTimeLeftStripViewModel?,
        overviewFacts: [PeekFactRowViewModel],
        severalTable: PeekSeveralComparisonTableViewModel?,
        bookTab: PeekBookTabViewModel?,
        newsItems: [PeekNewsItemViewModel],
        newsSourceCaption: String?,
        openNewsArticle: TradeNewsArticleReaderViewModel? = nil,
        detailGroups: [PeekDetailGroupViewModel],
        commandBar: PeekCommandBarViewModel,
        footer: PeekFooterViewModel,
        openReturnAction: PeekCommandAction,
        alertPreview: PeekAlertPreviewViewModel? = nil,
        isWaitingForMarket: Bool
    ) {
        self.isOpen = isOpen
        self.isDocked = isDocked
        self.isFloating = isFloating
        self.isLockedRedacted = isLockedRedacted
        self.layout = layout
        self.kind = kind
        self.target = target
        self.accessibilityLabel = accessibilityLabel
        self.panelWidth = panelWidth
        self.panelHeight = panelHeight
        self.bodyHeight = bodyHeight
        self.activeTab = activeTab
        self.isOverviewVisible = isOverviewVisible
        self.isBookVisible = isBookVisible
        self.isNewsVisible = isNewsVisible
        self.isDetailsVisible = isDetailsVisible
        self.usesScrollShadowOnActiveTab = usesScrollShadowOnActiveTab
        self.titleBar = titleBar
        self.head = head
        self.tabRow = tabRow
        self.stage = stage
        self.optionTimeLeftStrip = optionTimeLeftStrip
        self.overviewFacts = overviewFacts
        self.severalTable = severalTable
        self.bookTab = bookTab
        self.newsItems = newsItems
        self.newsSourceCaption = newsSourceCaption
        self.openNewsArticle = openNewsArticle
        self.detailGroups = detailGroups
        self.commandBar = commandBar
        self.footer = footer
        self.openReturnAction = openReturnAction
        self.alertPreview = alertPreview
        self.isWaitingForMarket = isWaitingForMarket
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isOpen = try c.decode(Bool.self, forKey: .isOpen)
        isDocked = try c.decode(Bool.self, forKey: .isDocked)
        isFloating = try c.decode(Bool.self, forKey: .isFloating)
        isLockedRedacted = try c.decode(Bool.self, forKey: .isLockedRedacted)
        layout = try c.decode(PeekLayoutGeometry.self, forKey: .layout)
        kind = try c.decode(PeekKind.self, forKey: .kind)
        target = try c.decode(PeekResolvedTarget.self, forKey: .target)
        accessibilityLabel = try c.decode(String.self, forKey: .accessibilityLabel)
        panelWidth = try c.decode(Double.self, forKey: .panelWidth)
        panelHeight = try c.decode(Double.self, forKey: .panelHeight)
        bodyHeight = try c.decode(Double.self, forKey: .bodyHeight)
        activeTab = try c.decode(PeekTabId.self, forKey: .activeTab)
        isOverviewVisible = try c.decode(Bool.self, forKey: .isOverviewVisible)
        isBookVisible = try c.decode(Bool.self, forKey: .isBookVisible)
        isNewsVisible = try c.decode(Bool.self, forKey: .isNewsVisible)
        isDetailsVisible = try c.decode(Bool.self, forKey: .isDetailsVisible)
        usesScrollShadowOnActiveTab = try c.decode(Bool.self, forKey: .usesScrollShadowOnActiveTab)
        titleBar = try c.decode(PeekTitleBarViewModel.self, forKey: .titleBar)
        head = try c.decode(PeekHeadViewModel.self, forKey: .head)
        tabRow = try c.decode(PeekTabRowViewModel.self, forKey: .tabRow)
        stage = try c.decode(PeekStageViewModel.self, forKey: .stage)
        optionTimeLeftStrip = try c.decodeIfPresent(PeekOptionTimeLeftStripViewModel.self, forKey: .optionTimeLeftStrip)
        overviewFacts = try c.decode([PeekFactRowViewModel].self, forKey: .overviewFacts)
        severalTable = try c.decodeIfPresent(PeekSeveralComparisonTableViewModel.self, forKey: .severalTable)
        bookTab = try c.decodeIfPresent(PeekBookTabViewModel.self, forKey: .bookTab)
        newsItems = try c.decode([PeekNewsItemViewModel].self, forKey: .newsItems)
        newsSourceCaption = try c.decodeIfPresent(String.self, forKey: .newsSourceCaption)
        openNewsArticle = try c.decodeIfPresent(TradeNewsArticleReaderViewModel.self, forKey: .openNewsArticle)
        detailGroups = try c.decode([PeekDetailGroupViewModel].self, forKey: .detailGroups)
        commandBar = try c.decode(PeekCommandBarViewModel.self, forKey: .commandBar)
        footer = try c.decode(PeekFooterViewModel.self, forKey: .footer)
        openReturnAction = try c.decode(PeekCommandAction.self, forKey: .openReturnAction)
        alertPreview = try c.decodeIfPresent(PeekAlertPreviewViewModel.self, forKey: .alertPreview)
        isWaitingForMarket = try c.decode(Bool.self, forKey: .isWaitingForMarket)
    }
}

/// What happened, for a row of the replay card.
public enum PeekReplayEventKind: String, Sendable, Hashable, Codable, CaseIterable {
    case fill
    case order
    case cancel
    case alert
    case connection
    case news
}

/// Single event row inside the `"This Moment"` replay inspector card (`FEATURE-SPEC.md` §3, `inspector.js` `moment`).
public struct PeekReplayMomentRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let timeText: String
    public let text: String
    public let kind: PeekReplayEventKind
    public let referenceId: String
    public let selectionTarget: WorkspaceSelection?
    public let isSelected: Bool
    public let replayTradeDate: TradeDate
    public let replayRelativeMinuteET: Int
}

/// Replay-only `"This Moment · <Day>, <Time> ET"` inspector card listing events in the 60 minutes ending at the playhead (`FEATURE-SPEC.md` §3, `inspector.js` lines 119–127).
public struct PeekReplayMomentCardViewModel: Sendable, Hashable, Codable {
    public let isVisible: Bool
    public let titleText: String
    public let whenText: String
    public let rows: [PeekReplayMomentRowViewModel]
    public let isEmpty: Bool
    public let emptyText: String
}

// MARK: - Direction Key Enum for Arrow-Key Walk

/// Arrow-key step direction for `KeelStore.walkPeekSelection` (`PANEL.md` R3).
public enum PeekWalkKey: String, Sendable, Hashable, Codable, CaseIterable {
    case up
    case down
    case left
    case right
}

// MARK: - KeelStore Peek View Model, Walk, Dock/Float, & Command Extensions (`T17`)

extension KeelStore {

    /// Reads the trade date out of a `.tradeDay(id:)` identifier: `d-20261203` or `20261203`, `2026-12-03`, or the days before today (`d-1`, `d0`, `-1`).
    public func peekTradeDate(from rawId: String) -> TradeDate? {
        var text = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("d") { text = String(text.dropFirst()) }
        let digits = text.filter(\.isNumber)
        if digits.count == 8 { return TradeDate(yyyymmdd: digits) }
        guard let offset = Int(text) else { return nil }
        return SessionSchedule.usEquities.tradeDate(at: clock.now).addingCalendarDays(offset)
    }

    /// The identifier of the day tile on `Filled`.
    static func peekTradeDayId(_ date: TradeDate) -> String {
        "d-" + String(format: "%04d-%02d-%02d", date.year, date.month, date.day)
    }

    /// The selection as the day tiles write it: the same day may have been named by its distance from today.
    func selectionAsPeekTile(_ selection: WorkspaceSelection) -> WorkspaceSelection {
        guard case .tradeDay(let id) = selection, let date = peekTradeDate(from: id) else { return selection }
        return .tradeDay(id: Self.peekTradeDayId(date))
    }

    private var selectionOfPeekTile: WorkspaceSelection? { previewSelection.map(selectionAsPeekTile) }

    /// Starts the replay of `tradeDate`. The replay counts its days from the one it stands on.
    private func enterPeekReplay(tradeDate: TradeDate, relativeMinuteET: Int) {
        let moment = replayEngine.moment
        _ = enterReplay(
            dayOffset: moment.tradeDayOffset + tradeDate.calendarDays(from: moment.tradeDate),
            relativeMinuteET: relativeMinuteET
        )
    }

    // MARK: - Public View-Model Builders (`peekPanelViewModel` & `peekReplayMomentCardViewModel`)

    /// Builds the unified `PeekPanelViewModel` for the current workspace selection across all 11 `PANEL.md` §3.2 kinds.
    public func peekPanelViewModel(
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth,
        windowHeight: Double = PeekLayoutGeometry.defaultWindowHeight
    ) -> PeekPanelViewModel {
        let moment = replayEngine.moment
        let now = clock.now
        if let cached = cachedPeekPanelEntry,
           isCurrent(version: cached.version, builtAt: cached.now, now: now),
           cached.isReplaying == replayEngine.isReplaying,
           cached.moment == moment,
           cached.isOpen == overlays.isPeekOpen {
            let activeFloatingOrigin: PeekPanelPoint? = overlays.isPeekFloating ? peekState.floatingOrigin : nil
            let cachedOrigin: PeekPanelPoint? = cached.isFloating
                ? PeekPanelPoint(x: cached.vm.layout.panelRect.x, y: cached.vm.layout.panelRect.y)
                : nil
            if cached.width == windowWidth,
               cached.height == windowHeight,
               cached.isFloating == overlays.isPeekFloating,
               cachedOrigin == activeFloatingOrigin {
                return cached.vm
            }
            let layout = PeekLayoutGeometry.compute(
                isOpen: overlays.isPeekOpen,
                floatingOrigin: activeFloatingOrigin,
                panelHeight: cached.vm.panelHeight,
                windowWidth: windowWidth,
                windowHeight: windowHeight,
                isSidebarVisible: isSidebarVisible,
                page: navigation.page,
                displayMode: navigation.activeDisplayMode,
                portfolioTab: portfolioState.activeTab,
                columnLayout: portfolioState.columnLayout,
                isWhatIfOpen: isWhatIfOpen
            )
            let isDockedNow = overlays.isPeekOpen && (activeFloatingOrigin == nil)
            let dragTip = localizer.string(isDockedNow ? "peek.bar.dragDocked" : "peek.bar.dragFloating")
            let patched = cached.vm.withPlacement(layout: layout, dragTooltip: dragTip)
            cachedPeekPanelEntry = (
                cached.version,
                cached.now,
                windowWidth,
                windowHeight,
                cached.isReplaying,
                cached.moment,
                cached.isOpen,
                overlays.isPeekFloating,
                patched
            )
            return patched
        }
        viewModelBuildCount &+= 1
        let activeFloatingOrigin: PeekPanelPoint? = overlays.isPeekFloating ? peekState.floatingOrigin : nil
        let isDockedNow = overlays.isPeekOpen && (activeFloatingOrigin == nil)

        let peekClock = PeekClockSnapshot(
            replayMoment: moment.isLive ? nil : moment,
            now: clock.now,
            shownClock: localizer.clock
        )

        let posRows = currentPortfolioPositionRows()
        let posRowsById = Dictionary(posRows.map { ($0.id, $0) }) { first, _ in first }
        let acct = currentEffectiveAccountFigures(positionRows: posRows)
        let positions = effectivePositions
        let openOrders = effectiveOpenOrders
        let completedOrders = effectiveCompletedOrders
        let allExecutions = resolvedAllExecutionsForPeek()

        let resolved = resolvePeekTarget(
            positions: positions,
            openOrders: openOrders,
            completedOrders: completedOrders,
            executions: allExecutions
        )
        let marketData = PeekMarketData(
            needs: market.needs(for: .peek),
            hub: market,
            replayDate: moment.isLive ? nil : moment.tradeDate,
            staleAsOf: stalePeekReadings()
        )
        let dayContracts: [Contract] = if case .tradingDay(let date) = resolved {
            peekDayContracts(date, executions: fillsOfRunningDay)
        } else {
            []
        }

        let previewed: Position? = if case .stockPosition(let id, _) = resolved { positions.first { $0.id == id } } else { nil }
        let shownPositionIds: Set<String> = switch resolved {
        case .stockPosition(let id, _), .optionPosition(let id, _): [id]
        case .severalPositions(let ids, _): Set(ids)
        case .symbol, .index, .workingOrder, .fill, .cancelledOrder, .optionContract, .notification, .tradingDay, .trade, .alert: []
        }
        let context = PeekBuildContext(
            clock: peekClock,
            account: acct,
            positions: positions,
            positionRowsById: posRowsById,
            openOrders: openOrders,
            completedOrders: completedOrders,
            executions: allExecutions,
            // In a replay an alert that was made later is not there yet.
            alerts: moment.isLive ? alertEngineState.rules : alertEngineState.rules.filter { $0.createdAt <= moment.timestamp },
            watchlists: watchlists,
            notificationEntries: notificationEntries,
            market: marketData,
            present: PeekPresentAccount(
                account: liveAccount,
                positions: livePositions,
                executions: fillsOfRunningDay,
                since: newYorkDay.easternDate(minuteOfDay: 0),
                contracts: dayContracts,
                now: now
            ),
            orderPlacedAtById: peekState.sessionOrderPlacedAtById,
            fillQuotes: peekState.fillQuotes,
            activeWorkspaceSymbol: navigation.activeSymbol,
            preferredTab: peekState.preferredTab,
            selectedRange: peekState.selectedRange,
            contractPictureMode: peekState.contractPictureMode,
            isMoreMenuOpen: overlays.isPeekMoreMenuOpen,
            isDocked: isDockedNow,
            riseAndFall: settings.riseAndFall,
            orderWording: settings.orderWording,
            tradeGate: tradeGate,
            ownClientId: gatewayInfo?.clientId ?? 0,
            orderNotices: moment.isLive ? trading.answers.notices : [:],
            localizer: localizer,
            phraseBook: phraseBook,
            isDisconnected: moment.isLive && !connectionState.isConnected,
            areServersAway: areServersAway,
            lostText: connectionState.isConnected ? nil : currentLostConnectionTimeText(),
            ordersNotKnownText: ordersNotKnownText,
            arePositionsKnown: arePositionsKnown || !connectionState.isConnected || replayEngine.isReplaying,
            dilutedCost: previewed.flatMap(dilutedCostViewModel),
            priceReasons: peekPriceReasons(of: marketData),
            lateCandles: Set(market.lateCandles.values),
            isPositionStanding: standingOfAll(posRows.filter { shownPositionIds.contains($0.id) }) != nil,
            readArticleIds: tradeDetailState.readArticleIds
        )

        let payload: PeekKindPayload
        switch resolved {
        case .stockPosition(let id, let fallbackSym):
            if let pos = positions.first(where: { $0.id == id }) {
                payload = PeekPositionKinds.buildStockPosition(position: pos, context: context)
            } else {
                payload = PeekMarketAndNoticeKinds.buildSymbol(symbol: fallbackSym, context: context)
            }
        case .optionPosition(let id, let fallbackSym):
            if let pos = positions.first(where: { $0.id == id }) {
                payload = PeekPositionKinds.buildOptionPosition(position: pos, context: context)
            } else {
                payload = PeekMarketAndNoticeKinds.buildSymbol(symbol: fallbackSym, context: context)
            }
        case .severalPositions(let ids, _):
            let selected = ids.compactMap { id in positions.first(where: { $0.id == id }) }
            payload = PeekPositionKinds.buildSeveralPositions(
                selectedPositions: selected,
                lineOrderIds: ids,
                context: context
            )
        case .symbol(let sym):
            payload = PeekMarketAndNoticeKinds.buildSymbol(symbol: sym, context: context)
        case .index(let sym):
            payload = PeekMarketAndNoticeKinds.buildIndex(symbol: sym, context: context)
        case .workingOrder(let id, let fallbackSym):
            if let ord = openOrders.first(where: { $0.id == id }) {
                payload = PeekOrderAndFillKinds.buildWorkingOrder(order: ord, context: context)
            } else {
                payload = PeekMarketAndNoticeKinds.buildSymbol(symbol: fallbackSym, context: context)
            }
        case .fill(let id, let fallbackSym):
            if let exec = allExecutions.first(where: { $0.id == id || $0.execId == id }) {
                payload = PeekOrderAndFillKinds.buildFill(execution: exec, context: context)
            } else {
                payload = PeekMarketAndNoticeKinds.buildSymbol(symbol: fallbackSym, context: context)
            }
        case .cancelledOrder(let id, let fallbackSym):
            if let comp = completedOrders.first(where: { $0.id == id || $0.order.id == id }) {
                payload = PeekOrderAndFillKinds.buildCancelledOrder(completed: comp, context: context)
            } else {
                payload = PeekMarketAndNoticeKinds.buildSymbol(symbol: fallbackSym, context: context)
            }
        case .optionContract(let contract):
            payload = PeekMarketAndNoticeKinds.buildOptionContract(contract: contract, context: context)
        case .notification(let id, let fallbackSym):
            if let entry = notificationEntries.first(where: { $0.id == id }) {
                payload = PeekMarketAndNoticeKinds.buildNotification(entry: entry, item: asItIsNow(entry.item), context: context)
            } else {
                payload = PeekMarketAndNoticeKinds.buildSymbol(symbol: fallbackSym, context: context)
            }
        case .tradingDay(let date):
            payload = PeekOrderAndFillKinds.buildTradingDay(tradeDate: date, context: context)
        case .trade(let trade):
            payload = PeekOrderAndFillKinds.buildRecordedTrade(trade, isKeptFill: tradeHistory.isKeptFill(trade.id), context: context)
        case .alert(let id, let fallbackSym):
            if let rule = alertEngineState.rules.first(where: { $0.id == id }) {
                let status = alertStatusLine(for: rule)
                let remark = alertRemark(rule)
                let resolvedIntervalId = resolvedAlertPreviewChartIntervalId(for: rule)
                let alertCtx = makeAlertPreviewSubjectContext(for: rule, marketData: marketData, account: acct)
                let fastMovePct: Double? = {
                    guard rule.condition.kind == .fastRise || rule.condition.kind == .fastFall else { return nil }
                    let mins = rule.condition.parameters.int(for: .windowMinutes, default: 5) ?? 5
                    let key = rule.subject.contract?.id ?? rule.subject.underlyingSymbol ?? ""
                    guard !key.isEmpty, let win = alertEngineState.fastMoveWindows[key] else { return nil }
                    if case .ready(_, _, let pctChange) = win.evaluate(windowMinutes: mins, now: clock.now) {
                        return pctChange
                    }
                    return nil
                }()
                let stock = rule.subject.underlyingSymbol.map(PeekBuildContext.normalized).flatMap { equityOrIndexContract(forSymbol: $0) }
                let priceNow = priceOfNow(
                    of: stock, quote: alertCtx.quote, key: stock.map { alertPreviewChartSeries(of: $0, intervalId: resolvedIntervalId).key }
                )
                payload = PeekAlertKind.buildAlert(
                    rule: rule,
                    context: context,
                    alertStatus: status,
                    alertRemark: remark,
                    alertContext: alertCtx,
                    chartIntervalId: resolvedIntervalId,
                    fastMoveChangePercent: fastMovePct,
                    priceOfNow: priceNow,
                    asOfText: asOfOldPrice(alertCtx.quote)
                )
            } else {
                payload = PeekMarketAndNoticeKinds.buildSymbol(symbol: fallbackSym ?? navigation.activeSymbol, context: context)
            }
        }
        let localized = context.localizedPayload(payload)

        let panelHeight = (localized.footer.isVisible || localized.kind == .alert)
            ? PeekPanelMetrics.referenceHeightWithFoot
            : PeekPanelMetrics.referenceHeightWithoutFoot

        let layout = PeekLayoutGeometry.compute(
            isOpen: overlays.isPeekOpen,
            floatingOrigin: activeFloatingOrigin,
            panelHeight: panelHeight,
            windowWidth: windowWidth,
            windowHeight: windowHeight,
            isSidebarVisible: isSidebarVisible,
            page: navigation.page,
            displayMode: navigation.activeDisplayMode,
            portfolioTab: portfolioState.activeTab,
            columnLayout: portfolioState.columnLayout,
            isWhatIfOpen: isWhatIfOpen
        )

        let activeTab = localized.tabRow.activeTab
        let openNewsArticleVM: TradeNewsArticleReaderViewModel?
        if overlays.isPeekOpen,
           !isLocked,
           activeTab == .news,
           resolved.supportsNewsTab,
           let openArt = peekState.openNewsArticle,
           openArt.target == resolved {
            openNewsArticleVM = makePeekNewsArticleReaderViewModel(from: openArt)
        } else {
            openNewsArticleVM = nil
        }

        let builtVM = PeekPanelViewModel(
            isOpen: overlays.isPeekOpen,
            isDocked: layout.isDocked,
            isFloating: layout.isFloating,
            isLockedRedacted: isLocked,
            layout: layout,
            kind: localized.kind,
            target: resolved,
            accessibilityLabel: localized.accessibilityLabel,
            panelWidth: PeekPanelMetrics.panelWidth,
            panelHeight: panelHeight,
            bodyHeight: localized.bodyHeight,
            activeTab: activeTab,
            isOverviewVisible: activeTab == .overview,
            isBookVisible: activeTab == .book,
            isNewsVisible: activeTab == .news,
            isDetailsVisible: activeTab == .details,
            usesScrollShadowOnActiveTab: localized.usesScrollShadowOnActiveTab,
            titleBar: localized.titleBar,
            head: localized.head,
            tabRow: localized.tabRow,
            stage: localized.stage,
            optionTimeLeftStrip: localized.optionTimeLeftStrip,
            overviewFacts: localized.overviewFacts,
            severalTable: localized.severalTable,
            bookTab: localized.bookTab,
            newsItems: localized.newsItems,
            newsSourceCaption: localized.newsSourceCaption,
            openNewsArticle: openNewsArticleVM,
            detailGroups: localized.detailGroups,
            commandBar: localized.commandBar,
            footer: localized.footer,
            openReturnAction: localized.openReturnAction,
            alertPreview: localized.alertPreview,
            isWaitingForMarket: marketData.isIncomplete
        )
        cachedPeekPanelEntry = (
            stateVersion,
            now,
            windowWidth,
            windowHeight,
            replayEngine.isReplaying,
            moment,
            overlays.isPeekOpen,
            overlays.isPeekFloating,
            builtVM
        )
        return builtVM
    }

    /// Builds the `"This Moment · <Day>, <Time> ET"` replay inspector card (`FEATURE-SPEC.md` §3, `inspector.js` lines 119–127).
    ///
    /// Visible strictly while Day Replay is active (`replayEngine.isReplaying == true`), showing up to 6 events
    /// from the 60-minute window `(at - 60, at]` newest first.
    public func peekReplayMomentCardViewModel() -> PeekReplayMomentCardViewModel {
        let emptySentence = localizer.string("peek.replayMoment.empty")
        guard replayEngine.isReplaying else {
            return PeekReplayMomentCardViewModel(
                isVisible: false,
                titleText: "",
                whenText: "",
                rows: [],
                isEmpty: true,
                emptyText: emptySentence
            )
        }
        let m = replayEngine.moment
        let wall = EasternWallTime(date: m.timestamp)
        let isToday = m.tradeDate == SessionSchedule.usEquities.tradeDate(at: clock.now)
        let whenText = (localizer.clock.isDefault && localizer.language == .english)
            ? "\(wall.calendarDate.label), \(localizer.clock.time(minute: m.calendarMinuteET)) ET"
            : localizer.formattedDateAndTime(of: m.timestamp, includeWeekday: true, includeZone: true)
        let titleText = localizer.format("peek.replayMoment.title", whenText)

        let matchingEvents = replayEngine.timelineEvents()
            .filter { ev in
                ev.timestamp <= m.timestamp && ev.timestamp > m.timestamp.addingTimeInterval(-3_600)
            }
            .reversed()
            .prefix(6)

        let rows: [PeekReplayMomentRowViewModel] = matchingEvents.enumerated().map { idx, ev in
            let selTarget: WorkspaceSelection?
            switch ev.kind {
            case .fill:
                selTarget = ev.referenceId.isEmpty ? nil : importedTrade(of: ev).map { .trade($0.id) } ?? .fill(id: ev.referenceId)
            case .order:
                selTarget = ev.referenceId.isEmpty ? nil : .order(id: ev.referenceId)
            case .cancel:
                selTarget = (isToday && !ev.referenceId.isEmpty) ? .cancelledOrder(id: ev.referenceId) : nil
            case .alert:
                selTarget = ev.referenceId.isEmpty ? nil : .alert(id: ev.referenceId)
            case .connection, .news:
                selTarget = nil
            }
            let eventWall = EasternWallTime(date: ev.timestamp)
            let timeText = localizer.clock.isDefault
                ? localizer.clock.time(minute: eventWall.minuteOfDay)
                : localizer.formattedTime(of: ev.timestamp, relativeTo: m.tradeDate)
            return PeekReplayMomentRowViewModel(
                id: "insp-m-\(idx)-\(ev.id)",
                timeText: timeText,
                text: ev.text,
                kind: PeekReplayEventKind(rawValue: ev.kind.rawValue) ?? .connection,
                referenceId: ev.referenceId,
                selectionTarget: selTarget,
                isSelected: (selTarget != nil) && (selection == selTarget),
                replayTradeDate: m.tradeDate,
                replayRelativeMinuteET: eventWall.calendarDate.calendarDays(from: m.tradeDate) * 1_440 + eventWall.minuteOfDay
            )
        }

        return PeekReplayMomentCardViewModel(
            isVisible: true,
            titleText: titleText,
            whenText: whenText,
            rows: rows,
            isEmpty: rows.isEmpty,
            emptyText: emptySentence
        )
    }

    public func selectReplayMomentEvent(_ row: PeekReplayMomentRowViewModel) {
        let act = LoggedAct(log, "select-replay-moment-event"); defer { act.end() }
        guard let target = row.selectionTarget else { act.no("let target = row.selectionTarget"); return }
        peekState.previewedOptionContract = nil
        setSelection(target)
    }

    public func jumpToReplayMomentEvent(_ row: PeekReplayMomentRowViewModel) {
        let act = LoggedAct(log, "jump-to-replay-moment-event"); defer { act.end() }
        enterPeekReplay(tradeDate: row.replayTradeDate, relativeMinuteET: row.replayRelativeMinuteET)
    }

    // MARK: - Open, Close, Dock, Float, Tab, Range, & Picture Actions (`PANEL.md` R1–R2, R4, R11)

    /// Opens Peek at its docked home (`PANEL.md` R2: reopening always starts docked, never floating).
    public func openPeek() {
        let act = LoggedAct(log, "open-peek"); defer { act.end() }
        guard !overlays.isPeekOpen, isPreviewPossible else { act.no("!overlays.isPeekOpen, isPreviewPossible"); return }
        if !isBellPreviewActive {
            snapSelectionToGalleryTileIfNeeded()
        }
        settlePreviewSelection(isOpening: true)
        cancelAndClearPeekNewsArticle()
        peekState.floatingOrigin = nil
        peekState.dragSessionStartOrigin = nil
        setT17PeekOverlayFlags(isOpen: true, isFloating: false, isMoreMenuOpen: false)
    }

    /// Closes Peek without committing navigation, restoring the Trade page's symbol selection if a Watchlist row was only previewed (`PANEL.md` R4).
    public func closePeek() {
        let act = LoggedAct(log, "close-peek"); defer { act.end() }
        cancelAndClearPeekNewsArticle()
        peekState.floatingOrigin = nil
        peekState.dragSessionStartOrigin = nil
        closeQuickLook()
    }

    /// Toggles Peek open (docked at home) or closed (`Space` / `⌘Y`).
    public func togglePeek() {
        let act = LoggedAct(log, "toggle-peek"); defer { act.end() }
        if overlays.isPeekOpen {
            closePeek()
        } else {
            openPeek()
        }
    }

    /// Begins a title-bar drag gesture from the current panel rect (`> 3 pt` threshold before detaching to float; `Q-Peek.src.html` line 1236).
    public func beginPeekTitleBarDrag(
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth,
        windowHeight: Double = PeekLayoutGeometry.defaultWindowHeight
    ) {
        guard overlays.isPeekOpen else { return }
        let vm = peekPanelViewModel(windowWidth: windowWidth, windowHeight: windowHeight)
        peekState.dragSessionStartOrigin = PeekPanelPoint(x: vm.layout.panelRect.x, y: vm.layout.panelRect.y)
    }

    /// Updates a title-bar drag by `(deltaX, deltaY)` from the drag start; detaches to float once movement exceeds `3 pt` (`PANEL.md` R2).
    public func updatePeekTitleBarDrag(
        deltaX: Double,
        deltaY: Double,
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth,
        windowHeight: Double = PeekLayoutGeometry.defaultWindowHeight
    ) {
        guard overlays.isPeekOpen else { return }
        if peekState.dragSessionStartOrigin == nil {
            beginPeekTitleBarDrag(windowWidth: windowWidth, windowHeight: windowHeight)
        }
        guard let start = peekState.dragSessionStartOrigin else { return }
        let distance = hypot(deltaX, deltaY)
        guard overlays.isPeekFloating || distance >= PeekLayoutGeometry.dragThresholdPoints else {
            return
        }
        let clamped = PeekLayoutGeometry.clampFloatingOrigin(
            PeekPanelPoint(x: start.x + deltaX, y: start.y + deltaY),
            windowWidth: windowWidth,
            windowHeight: windowHeight
        )
        let becameFloating = !overlays.isPeekFloating
        guard becameFloating || peekState.floatingOrigin != clamped else { return }
        peekState.floatingOrigin = clamped
        setT17PeekFloatingDuringDrag()
    }

    public func endPeekTitleBarDrag() {
        let act = LoggedAct(log, "end-peek-title-bar-drag"); defer { act.end() }
        peekState.dragSessionStartOrigin = nil
    }

    /// Directly floats the Peek panel to `origin`, clamped inside the window bounds (`PANEL.md` R2).
    public func floatPeek(
        to origin: PeekPanelPoint,
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth,
        windowHeight: Double = PeekLayoutGeometry.defaultWindowHeight
    ) {
        let act = LoggedAct(log, "float-peek", ["windowWidth": windowWidth, "windowHeight": windowHeight]); defer { act.end() }
        guard overlays.isPeekOpen else { act.no("overlays.isPeekOpen"); return }
        peekState.floatingOrigin = PeekLayoutGeometry.clampFloatingOrigin(
            origin,
            windowWidth: windowWidth,
            windowHeight: windowHeight
        )
        peekState.dragSessionStartOrigin = nil
        setT17PeekOverlayFlags(isOpen: true, isFloating: true, isMoreMenuOpen: overlays.isPeekMoreMenuOpen)
    }

    /// Double-clicking the title bar returns a floating Peek panel to its docked home beside the content (`PANEL.md` R2).
    public func dockPeekHome() {
        let act = LoggedAct(log, "dock-peek-home"); defer { act.end() }
        guard overlays.isPeekOpen else { act.no("overlays.isPeekOpen"); return }
        peekState.floatingOrigin = nil
        peekState.dragSessionStartOrigin = nil
        setT17PeekOverlayFlags(isOpen: true, isFloating: false, isMoreMenuOpen: overlays.isPeekMoreMenuOpen)
    }

    public func selectPeekTab(_ tab: PeekTabId) {
        let act = LoggedAct(log, "select-peek-tab", ["tab": String(describing: tab)]); defer { act.end() }
        // Clicking any tab — including `News` while an article is open — returns to the list (`PANEL.md` §4, `A239`).
        cancelAndClearPeekNewsArticle()
        peekState.preferredTab = tab
        setT17PeekOverlayFlags(isOpen: overlays.isPeekOpen, isFloating: overlays.isPeekFloating, isMoreMenuOpen: false)
    }

    public func selectPeekRange(_ range: PeekChartRange) {
        let act = LoggedAct(log, "select-peek-range", ["range": String(describing: range)]); defer { act.end() }
        peekState.selectedRange = range
        setT17PeekOverlayFlags(isOpen: overlays.isPeekOpen, isFloating: overlays.isPeekFloating, isMoreMenuOpen: false)
    }

    public func selectPeekContractPictureMode(_ mode: PeekContractPictureMode) {
        let act = LoggedAct(log, "select-peek-contract-picture-mode", ["mode": String(describing: mode)]); defer { act.end() }
        peekState.contractPictureMode = mode
        setT17PeekOverlayFlags(isOpen: overlays.isPeekOpen, isFloating: overlays.isPeekFloating, isMoreMenuOpen: false)
    }

    /// Resolves the candle length for `rule`: an active menu override for this alert while open,
    /// else the alert's own measured length, else the session choice for length-less alerts (`A164`).
    public func resolvedAlertPreviewChartIntervalId(for rule: AlertRule) -> String {
        if let override = alertPreviewIntervalOverride, override.ruleId == rule.id {
            return override.intervalId
        }
        return PeekAlertKind.naturalChartIntervalId(for: rule) ?? peekState.alertPreviewChartIntervalId
    }

    /// Sets the candle length for the Alert preview chart (`A164`).
    /// For kinds with a natural length, the choice holds only for this alert until the preview closes or moves to another alert.
    /// For kinds without a natural length, it holds for the session, affecting no other chart.
    public func selectPeekAlertChartInterval(_ intervalId: String) {
        let act = LoggedAct(log, "select-peek-alert-chart-interval", ["interval": intervalId]); defer { act.end() }
        let normalized = ChartIntervalCatalog.spec(for: intervalId).id
        let activeTarget = resolvePeekTarget(
            positions: effectivePositions,
            openOrders: effectiveOpenOrders,
            completedOrders: effectiveCompletedOrders,
            executions: resolvedAllExecutionsForPeek()
        )
        if case .alert(let ruleId, _) = activeTarget,
           let rule = alertEngineState.rules.first(where: { $0.id == ruleId }),
           PeekAlertKind.naturalChartIntervalId(for: rule) != nil {
            guard resolvedAlertPreviewChartIntervalId(for: rule) != normalized else { return }
            alertPreviewIntervalOverride = (ruleId: rule.id, intervalId: normalized)
        } else {
            alertPreviewIntervalOverride = nil
            guard peekState.alertPreviewChartIntervalId != normalized else { return }
            peekState.alertPreviewChartIntervalId = normalized
        }
        cachedPeekPanelEntry = nil
        _ = updatePeekMarketNeeds()
        notifyT16StateChanged()
    }

    /// Shared alert-row action executor used by both `NotificationsViewModel.perform` and the Alert preview buttons (`A164`).
    public func performAlertRowCommand(_ command: AlertRowCommand, onAlert id: String) async {
        guard let rule = alertEngineState.rules.first(where: { $0.id == id }) else { return }
        switch command {
        case .showChart:
            guard let symbol = rule.subject.underlyingSymbol else { return }
            setDisplayMode(.list, for: .trade)
            await selectSymbol(symbol, page: .trade, tradeSubView: .chart)
        case .edit:
            closePopover()
            openAlertWindow(.edit(ruleId: id))
        case .setOn(let isOn):
            await log.attempt("set alert enabled") { try await setAlertEnabled(id: id, isOn) }
        case .delete:
            await log.attempt("delete alert") { try await deleteAlert(id: id) }
        case .afterSound(let action):
            switch action {
            case .watchAgain: await log.attempt("set alert enabled") { try await setAlertEnabled(id: id, true) }
            case .turnOff: await log.attempt("set alert enabled") { try await setAlertEnabled(id: id, false) }
            case .notAgainToday: await log.attempt("quiet alert for today") { try await quietAlertForToday(id: id) }
            case .moveLevel: break
            }
        case .freeLine:
            openSettings(pane: .dataBudget)
        }
    }

    /// When a selected alert is deleted from anywhere (here, in the list, or via undo/sync), advance to the next alert in the list
    /// or close the preview if none remains — never falling back to the deleted alert's symbol (`A164`).
    internal func followDeletedAlertSelection(previousRules: [AlertRule]) {
        guard case .alert(let selectedId) = selection,
              previousRules.contains(where: { $0.id == selectedId }),
              !alertEngineState.rules.contains(where: { $0.id == selectedId }) else {
            return
        }
        if bellPreviewContext?.tab == .alerts,
           bellPreviewContext?.selection == .alert(id: selectedId),
           followDeletedAlertInBellPreview(previousRules: previousRules, deletedId: selectedId) {
            return
        }
        let survivingIds = Set(alertEngineState.rules.map(\.id))
        let isTradeOrCharts = (navigation.page == .trade || navigation.page == .charts)
        let previousList: [AlertRule] = {
            if isTradeOrCharts {
                return previousRules.filter { $0.subject.underlyingSymbol == navigation.activeSymbol }
            }
            if let sym = notificationsAlertSymbol {
                let filtered = previousRules.filter { $0.subject.underlyingSymbol == sym }
                if filtered.contains(where: { $0.id == selectedId }) {
                    return filtered
                }
            }
            return previousRules
        }()

        let nextRule: AlertRule? = {
            guard let idx = previousList.firstIndex(where: { $0.id == selectedId }) else {
                return previousList.first { survivingIds.contains($0.id) }
            }
            if let after = previousList[(idx + 1)...].first(where: { survivingIds.contains($0.id) }) {
                return after
            }
            if idx > 0, let before = previousList[..<idx].reversed().first(where: { survivingIds.contains($0.id) }) {
                return before
            }
            return nil
        }()

        if let nextRule {
            alertPreviewIntervalOverride = nil
            replaceSelection(with: .alert(id: nextRule.id))
            cachedPeekPanelEntry = nil
            if overlays.isPeekOpen {
                _ = updatePeekMarketNeeds()
            }
        } else {
            alertPreviewIntervalOverride = nil
            if overlays.isPeekOpen {
                closePeek()
            }
            setSelection(nil)
            cachedPeekPanelEntry = nil
        }
    }

    /// The alerts in the order shown by the Alerts list (`A164`).
    internal func currentAlertRulesForPeek() -> [AlertRule] {
        let rules = alertEngineState.rules
        guard let filterSym = notificationsAlertSymbol else { return rules }
        let filtered = rules.filter { $0.subject.underlyingSymbol == filterSym }
        if case .alert(let id) = selection, !filtered.contains(where: { $0.id == id }) {
            return rules
        }
        return filtered
    }

    /// Lightweight `AlertSubjectContext` built strictly from already-available store/market readings (zero extra requests).
    private func makeAlertPreviewSubjectContext(
        for rule: AlertRule,
        marketData: PeekMarketData,
        account: AccountFigures
    ) -> AlertSubjectContext {
        let sym = rule.subject.underlyingSymbol.map(PeekBuildContext.normalized)
        let stockContract = sym.flatMap { equityOrIndexContract(forSymbol: $0) }
        let quote = (sym.flatMap { marketData.quote($0).value } ?? stockContract.flatMap { liveQuote(for: $0) })?.withoutUnusablePrice
        var optionQuote: Quote?
        var position = rule.subject.position
        if case .option(let optContract, let held) = rule.subject {
            optionQuote = marketData.optionQuote(optContract).value ?? liveQuote(for: optContract)
            position = held ?? livePositions.first { $0.contract.holdingKey == optContract.holdingKey }
        } else if let sym, position == nil {
            position = livePositions.first { $0.contract.kind != .option && $0.contract.symbol == sym }
        }

        func liveAdjustedBars(of contract: Contract, intervalId: String) -> [Bar] {
            let spec = ChartIntervalCatalog.spec(for: intervalId)
            let reading = alertPreviewChartBars(of: contract, intervalId: intervalId)
            guard var bars = reading.value, !bars.isEmpty else { return [] }
            let endNote = alertPreviewChartEndNote(of: contract, intervalId: intervalId)
            if !replayEngine.isReplaying, endNote == nil {
                let moved = followingPrice(
                    bars,
                    quote: quote,
                    interval: spec.barInterval,
                    extendedHours: spec.barInterval.isIntraday,
                    of: contract
                )
                bars = moved.bars
            }
            return bars
        }

        let dailyBars: [Bar] = {
            guard let stockContract else { return [] }
            let adjusted = liveAdjustedBars(of: stockContract, intervalId: "D")
            if !adjusted.isEmpty { return adjusted }
            let key = PeekBarSeries.daily.request(for: stockContract, replayDate: nil).key
            if let bars = market.bars(key).value, !bars.isEmpty { return bars }
            if let sym, let cached = liveBarsBySeries[AlertBarSeriesKey(symbol: sym, interval: .day1)] { return cached }
            return []
        }()
        let fiveMinuteBars: [Bar] = {
            guard let stockContract else { return [] }
            if let naturalId = PeekAlertKind.naturalChartIntervalId(for: rule), naturalId != "D" {
                let naturalBars = liveAdjustedBars(of: stockContract, intervalId: naturalId)
                if !naturalBars.isEmpty { return naturalBars }
            }
            let todayBars = liveAdjustedBars(of: stockContract, intervalId: "5m")
            if !todayBars.isEmpty { return todayBars }
            let todayKey = PeekBarSeries.today.request(for: stockContract, replayDate: nil).key
            if let bars = market.bars(todayKey).value, !bars.isEmpty { return bars }
            if let sym, let cached = liveBarsBySeries[AlertBarSeriesKey(symbol: sym, interval: .minute5)] { return cached }
            let chartKey = alertPreviewChartSeries(of: stockContract, intervalId: resolvedAlertPreviewChartIntervalId(for: rule)).key
            if let bars = market.bars(chartKey).value, !bars.isEmpty { return bars }
            return []
        }()

        let dte = rule.subject.contract?.option.flatMap { TradeDate(yyyymmdd: $0.expiry) }.map {
            OptionExpiryTime.daysLeft(until: $0, at: clock.now)
        }
        let expiryLabel: String? = rule.subject.contract?.option.flatMap { opt -> String? in
            if localizer.language == .simplifiedChinese, let td = TradeDate(yyyymmdd: opt.expiry) {
                return WorkspaceDayNames(language: .simplifiedChinese).date(td)
            }
            return opt.shortExpiryLabel
        }
        let providers = market.newsProviders().value?.map(\.name) ?? []
        let schedule = sym.flatMap { market.facts($0).value?.schedule }
            ?? rule.subject.contract.map { SessionSchedule.schedule(for: $0) }
            ?? .usEquities

        return AlertSubjectContext(
            subject: rule.subject,
            quote: quote,
            optionQuote: optionQuote,
            position: position,
            workingStopPrice: sym.flatMap { workingStopPrice(forSymbol: $0, position: position) },
            account: account,
            dailyBars: dailyBars,
            fiveMinuteBars: fiveMinuteBars,
            oneMinuteBars: [],
            optionDaysToExpiry: dte,
            optionExpiryLabel: expiryLabel,
            newsProviders: providers,
            currentTradeDate: SessionSchedule.usEquities.tradeDate(at: clock.now),
            schedule: schedule
        )
    }

    public func togglePeekMoreMenu() {
        let act = LoggedAct(log, "toggle-peek-more-menu"); defer { act.end() }
        guard overlays.isPeekOpen else { act.no("overlays.isPeekOpen"); return }
        setPeekMoreMenuOpen(!overlays.isPeekMoreMenuOpen)
    }

    public func dismissPeekFirstUseHint() {
        let act = LoggedAct(log, "dismiss-peek-first-use-hint"); defer { act.end() }
        guard !peekState.isFirstUseHintDismissed else { act.no("!peekState.isFirstUseHintDismissed"); return }
        peekState.isFirstUseHintDismissed = true
        notifyT16StateChanged()
    }

    /// Focuses or clears a single option contract for Kind 7 (`Q-P-Contract`, `Payoff | Price` preview on the Option Chain).
    public func previewOptionContract(_ contract: Contract?) {
        let act = LoggedAct(log, "preview-option-contract", ["contract": contract]); defer { act.end() }
        if let contract {
            guard contract.kind == .option else { return }
            registerT16Contract(contract)
        }
        peekState.previewedOptionContract = contract
        clearPeekNewsArticleIfTargetChanged()
        notifyT16StateChanged()
    }

    /// Previews a Watchlist symbol without navigating away from or replacing `Trade`'s `navigation.activeSymbol` (`PANEL.md` R4).
    public func previewWatchlistSymbolInPeek(_ rawSymbol: String) {
        let act = LoggedAct(log, "preview-watchlist-symbol-in-peek", ["symbol": rawSymbol]); defer { act.end() }
        guard let norm = try? Contract.normalizeUSSymbol(rawSymbol) else { act.no("let norm = try? Contract.normalizeUSSymbol(rawSymbol)"); return }
        peekState.previewedOptionContract = nil
        if isPeekIndex(norm) {
            setSelection(.index(norm))
        } else {
            setSelection(.symbol(norm))
        }
    }

    /// Records or clears a known session order-placement timestamp (`nil` for startup IB open orders per `T23`).
    public func recordPeekOrderPlacedAt(_ date: Date?, forOrderId orderId: String) {
        if let date {
            peekState.sessionOrderPlacedAtById[orderId] = date
        } else {
            peekState.sessionOrderPlacedAtById.removeValue(forKey: orderId)
        }
        notifyT16StateChanged()
    }

    // MARK: - Multi-Position Selection (`QK11` `Several`, `⌘`-click, `⇧`-click, `⇧↑/↓`)

    /// `⌘`-click on a `Portfolio › Positions` (`List`) row adds or removes it from the multi-selection (`Q-Peek.src.html` `PK.multiPick`).
    @discardableResult
    public func toggleMultiSelectedPosition(id: String) -> Bool {
        let act = LoggedAct(log, "toggle-multi-selected-position", ["id": id]); defer { act.end() }
        let orderedIds = currentVisiblePortfolioPositionIds()
        guard orderedIds.contains(id) else { return act.no("orderedIds.contains(id)") }
        peekState.previewedOptionContract = nil
        let currentSelectedId: String? = {
            if case .position(let pid) = selection { return pid }
            return nil
        }()
        var base: [String] = !multiSelectedPositionIds.isEmpty
            ? multiSelectedPositionIds
            : (currentSelectedId.map { [$0] } ?? [])

        if let idx = base.firstIndex(of: id) {
            base.remove(at: idx)
        } else {
            base.append(id)
        }
        // Preserve table order in `multiIds` while remembering anchor
        peekState.multiSelectionAnchorId = id
        let nextSelId = base.contains(id) ? id : (base.last ?? id)
        let nextMulti = base.count > 1 ? base : []
        setT17SelectionAndMulti(selection: .position(id: nextSelId), multiIds: nextMulti)
        return true
    }

    /// `⇧`-click on a `Portfolio › Positions` (`List`) row selects the contiguous run from the anchor (`Q-Peek.src.html` `PK.multiPick`).
    @discardableResult
    public func extendMultiSelectedPositions(toId id: String) -> Bool {
        let act = LoggedAct(log, "extend-multi-selected-positions", ["id": id]); defer { act.end() }
        let orderedIds = currentVisiblePortfolioPositionIds()
        let currentSelectedId: String? = {
            if case .position(let pid) = selection { return pid }
            return nil
        }()
        let anchor: String = {
            if let a = peekState.multiSelectionAnchorId, orderedIds.contains(a) {
                return a
            }
            return currentSelectedId ?? id
        }()
        guard let i = orderedIds.firstIndex(of: anchor),
              let j = orderedIds.firstIndex(of: id) else {
            return act.no("let i = orderedIds.firstIndex(of: anchor), let j = orderedIds.firstIndex(of: id)")
        }
        peekState.previewedOptionContract = nil
        peekState.multiSelectionAnchorId = anchor
        let run = Array(orderedIds[min(i, j)...max(i, j)])
        setT17SelectionAndMulti(
            selection: .position(id: id),
            multiIds: run.count > 1 ? run : []
        )
        return true
    }

    /// An arrow key has gone to a row of the Portfolio tables: the preview follows, and several chosen positions are one again.
    public func walkPortfolioList(to selection: WorkspaceSelection) {
        let act = LoggedAct(log, "walk-portfolio-list"); defer { act.end() }
        if !multiSelectedPositionIds.isEmpty { setT17MultiSelectedPositionIds([]) }
        peekState.previewedOptionContract = nil
        setSelection(selection)
    }

    /// `⇧↑` / `⇧↓` extends or shrinks the contiguous `Positions` multi-selection by one row (`Q-Peek.src.html` `PK.multiStep`).
    @discardableResult
    public func stepMultiSelectedPositions(direction: Int) -> Bool {
        let act = LoggedAct(log, "step-multi-selected-positions", ["direction": direction]); defer { act.end() }
        guard navigation.page == .portfolio,
              navigation.portfolioDisplayMode == .list,
              portfolioState.activeTab == .positions,
              case .position(let curId) = selection else {
            return act.no("navigation.page == .portfolio, navigation.portfolioDisplayMode == .list, portfolioState...")
        }
        let orderedIds = currentVisiblePortfolioPositionIds()
        guard let curIdx = orderedIds.firstIndex(of: curId) else { return act.no("let curIdx = orderedIds.firstIndex(of: curId)") }
        let nextIdx = curIdx + (direction < 0 ? -1 : 1)
        guard orderedIds.indices.contains(nextIdx) else { return true }

        let anchor: String = {
            if !multiSelectedPositionIds.isEmpty,
               let a = peekState.multiSelectionAnchorId,
               orderedIds.contains(a) {
                return a
            }
            return curId
        }()
        guard let anchorIdx = orderedIds.firstIndex(of: anchor) else { return act.no("let anchorIdx = orderedIds.firstIndex(of: anchor)") }
        peekState.previewedOptionContract = nil
        peekState.multiSelectionAnchorId = anchor
        let run = Array(orderedIds[min(anchorIdx, nextIdx)...max(anchorIdx, nextIdx)])
        setT17SelectionAndMulti(
            selection: .position(id: orderedIds[nextIdx]),
            multiIds: run.count > 1 ? run : []
        )
        return true
    }

    // MARK: - Arrow-Key Walk, Keyboard Handling, & `Return` / Command Execution (`PANEL.md` R3, R4, R10)

    /// Walks the previewed selection with `↑`, `↓`, `←`, `→` (`⇧↑`/`⇧↓` for multi-select on `Positions`), keeping Peek open in place
    /// and preserving unread notifications and `Trade`'s `navigation.activeSymbol` (`PANEL.md` R3 & R4).
    @discardableResult
    public func walkPeekSelection(
        key: PeekWalkKey,
        isShift: Bool = false,
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth
    ) -> Bool {
        // 0. Bell preview walk (`↑` / `↓` across the bell's visible previewable list, leaving page behind untouched; `A170`).
        if overlays.isPeekOpen && isBellPreviewActive {
            guard key == .up || key == .down else { return false }
            return stepBellPreviewSequence(delta: key == .up ? -1 : 1)
        }

        // 1. Market Strip index walk (`←` / `→` across read-only indices); `↑` / `↓` go on in the list of the page.
        if case .index(let curSym) = previewSelection, key == .left || key == .right, !isPeekTileInFront(.index(curSym)) {
            peekState.previewedOptionContract = nil
            return stepMarketStripIndex(currentSymbol: curSym, delta: key == .left ? -1 : 1)
        }

        // 2. Option Chain contract walk (`↑/↓` walks strikes, `←/→` toggles Call vs Put) when previewing a contract on Option Chain
        if let contract = optionPreview,
           let opt = contract.option {
            return stepOptionChainContract(contract: contract, option: opt, key: key)
        }

        // 3. `⇧↑` / `⇧↓` multi-select step on `Portfolio › Positions` (`List`)
        if isShift && (key == .up || key == .down),
           navigation.page == .portfolio,
           navigation.portfolioDisplayMode == .list,
           portfolioState.activeTab == .positions,
           case .position = selection {
            return stepMultiSelectedPositions(direction: key == .up ? -1 : 1)
        }

        // A plain arrow clears multi-selection (`Q-Peek.src.html` line 708).
        if !multiSelectedPositionIds.isEmpty {
            setT17MultiSelectedPositionIds([])
        }

        // 4. 2D Gallery walk (`Portfolio` or `Trade` Gallery, Finder incomplete-last-row behavior)
        if navigation.activeDisplayMode == .gallery {
            return walkGalleryTilesForPeek(key: key, windowWidth: windowWidth)
        }

        // 5. List / table walk (`↑` / `↓`)
        guard key == .up || key == .down else { return false }
        let delta = (key == .up) ? -1 : 1
        return stepLinearSequenceForPeek(delta: delta)
    }

    /// Handles Peek keyboard gestures (`Space`, `Esc`, `Return`, `↑/↓/←/→`, `⇧↑/⇧↓`, `C`, `O`, `B`, `S`; `Q-Peek.src.html` `PK.hooks.key`).
    @discardableResult
    public func handlePeekKeyEvent(
        _ event: KeyInputEvent,
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth
    ) async -> Bool {
        guard !isLocked,
              !event.isEditingText,
              !overlays.isTextInputFocused,
              overlays.openMenuId == nil,
              overlays.contextMenu == nil,
              overlays.popover == nil,
              overlays.confirmationAlert == nil,
              overlays.sheet == nil,
              overlays.auxiliaryWindow == nil,
              !isOrderReviewOpen else {
            return false
        }

        // Escape: closes `More` menu first, then an open News article, then Peek panel (`PANEL.md` §4, `Q-Peek.src.html` line 982)
        if event.key == .escape && event.modifiers.isEmpty {
            if overlays.isPeekOpen && overlays.isPeekMoreMenuOpen {
                setPeekMoreMenuOpen(false)
                return true
            }
            if isPeekNewsArticleOpen {
                _ = closePeekNewsArticle()
                return true
            }
            if overlays.isPeekOpen {
                closePeek()
                return true
            }
            return false
        }

        let hasDisallowedModifiers = event.modifiers.contains(.command)
            || event.modifiers.contains(.control)
            || event.modifiers.contains(.option)
        if hasDisallowedModifiers {
            return false
        }

        // Space toggles Peek (unless timeline has focus). Holding Space does not toggle open and closed (`A170`).
        if event.key == .space && event.modifiers.isEmpty && !event.isTimelineFocused {
            if !event.isRepeat {
                togglePeek()
            }
            return true
        }

        let isShift = event.modifiers.contains(.shift)

        // R10: Visible key caps (`C`, `O`) and app Buy/Sell (`B`, `S`) while Peek is open
        if overlays.isPeekOpen && !isShift, case .character(let rawChar) = event.key {
            let upper = rawChar.uppercased()
            if upper == "C" || upper == "O" {
                let vm = peekPanelViewModel(windowWidth: windowWidth)
                if let btn = vm.commandBar.buttons.first(where: { $0.keyCap?.uppercased() == upper }) {
                    guard btn.isEnabled else {
                        if let why = btn.disabledReason {
                            raiseT16GateAlert(why, symbol: vm.target.primarySymbol)
                        }
                        return true
                    }
                    _ = await executePeekCommand(btn.action)
                    return true
                }
            }
            if upper == "B" || upper == "S" {
                let vm = peekPanelViewModel(windowWidth: windowWidth)
                if let btn = vm.commandBar.buttons.first(where: { $0.keyCap?.uppercased() == upper }) {
                    if btn.isEnabled {
                        _ = await executePeekCommand(btn.action)
                    } else if let why = btn.disabledReason {
                        raiseT16GateAlert(why, symbol: vm.target.primarySymbol)
                    }
                    return true
                }
                if let sym = vm.target.primarySymbol {
                    let side: OrderSide = (upper == "B") ? .buy : .sell
                    if let option = previewedOption(vm.target) {
                        return await openOrderTicket(for: option, side: side)
                    }
                    _ = openOrderTicket(symbol: sym, side: side)
                    return true
                }
            }
        }

        // While a news text is open in Peek, Up and Down step through headlines without walking the rows behind (`PANEL.md` §4, `A239`).
        if overlays.isPeekOpen && !overlays.isPeekMoreMenuOpen && !isShift && !event.isTimelineFocused && isPeekNewsArticleOpen,
           (event.key == .arrowUp || event.key == .arrowDown) {
            return stepPeekNewsArticle(delta: event.key == .arrowUp ? -1 : 1)
        }

        // Arrow keys walk the active list, strip, option chain, or gallery
        if !event.isTimelineFocused {
            switch event.key {
            case .arrowUp:
                if overlays.isPeekOpen || navigation.activeDisplayMode == .gallery || navigation.page == .portfolio || navigation.page == .history {
                    return walkPeekSelection(key: .up, isShift: isShift, windowWidth: windowWidth)
                }
            case .arrowDown:
                if overlays.isPeekOpen || navigation.activeDisplayMode == .gallery || navigation.page == .portfolio || navigation.page == .history {
                    return walkPeekSelection(key: .down, isShift: isShift, windowWidth: windowWidth)
                }
            case .arrowLeft:
                if overlays.isPeekOpen || navigation.activeDisplayMode == .gallery {
                    return walkPeekSelection(key: .left, isShift: isShift, windowWidth: windowWidth)
                }
            case .arrowRight:
                if overlays.isPeekOpen || navigation.activeDisplayMode == .gallery {
                    return walkPeekSelection(key: .right, isShift: isShift, windowWidth: windowWidth)
                }
            default:
                break
            }
        }

        // Return opens the full view of the previewed item (`PANEL.md` §3.1, `Q-Peek.src.html` `PK.open`)
        if event.key == .return && !isShift && (overlays.isPeekOpen || navigation.activeDisplayMode == .gallery) {
            return await activatePeekOpen(windowWidth: windowWidth)
        }

        return false
    }

    /// Executes the title-bar `Open` button or `Return` key (`PANEL.md` §3.1, `Q-Peek.src.html` `PK.open`).
    @discardableResult
    public func activatePeekOpen(
        windowWidth: Double = PeekLayoutGeometry.defaultWindowWidth
    ) async -> Bool {
        let act = LoggedAct(log, "activate-peek-open", ["windowWidth": windowWidth]); defer { act.end() }
        let vm = peekPanelViewModel(windowWidth: windowWidth)
        setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
        peekState.floatingOrigin = nil
        return act.said(await executePeekCommand(vm.openReturnAction))
    }

    /// Dispatches any `PeekCommandAction` to `KeelStore`'s existing Order Window, Review, Option Chain, Alert, Replay, Charts, or Notification handlers (`PANEL.md` R10).
    @discardableResult
    public func executePeekCommand(_ action: PeekCommandAction) async -> Bool {
        let act = LoggedAct(log, "execute-peek-command", ["action": String(describing: action)]); defer { act.end() }
        setT17PeekOverlayFlags(
            isOpen: overlays.isPeekOpen,
            isFloating: overlays.isPeekFloating,
            isMoreMenuOpen: false
        )

        switch action {
        case .addToPosition(let symbol, let side):
            return act.said(openOrderTicket(symbol: symbol, side: side, draftHandling: .keepDraft))

        case .reducePosition(let symbol, let side, let quantity):
            return act.said(openOrderTicket(symbol: symbol, side: side, draftHandling: .keepDraftOrSuggest(quantity: max(1, quantity))))

        case .closePositionReview(let positionId):
            guard let position = effectivePositions.first(where: { $0.id == positionId && $0.quantity != 0 }) else {
                return act.no()
            }
            return act.said(await openClosingReview(contractId: position.contract.id))

        case .openOptionChain(let symbol, let focusContract):
            setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
            peekState.floatingOrigin = nil
            if let focusContract, let opt = focusContract.option {
                let heldPos = effectivePositions.first { $0.contract.holdingKey == focusContract.holdingKey }
                let focusAsk = (heldPos?.quantity ?? 1) < 0
                peekState.focusedChainCursor = PeekOptionChainCursorFocus(
                    underlyingSymbol: symbol,
                    expiryCode: opt.expiry,
                    strike: opt.strike,
                    right: opt.right,
                    focusAskSide: focusAsk,
                    tradingClass: opt.tradingClass
                )
            }
            await selectSymbol(symbol, page: .trade, tradeSubView: .optionChain)
            return true

        case .addProtectiveStop(let symbol, let side, let quantity, let stopPrice):
            // The same function as `Add Stop…` in the menu Trade, so both propose the same.
            if let position = effectivePositions.first(where: { $0.contract.symbol == symbol && $0.contract.kind != .option && $0.quantity != 0 }) {
                return act.said(await openProtectiveStopTicket(of: position))
            }
            return await openCustomPeekOrderDraft(
                contract: market.knownContract(symbol),
                rawSymbol: symbol,
                side: side,
                orderType: "STP",
                quantity: quantity,
                limitPrice: nil,
                stopPrice: stopPrice,
                tif: .gtc
            )

        case .modifyOrder(let orderId):
            return act.said(openModifyOrderReview(orderId: orderId))

        case .cancelOrder(let orderId):
            return act.said(askCancelOrder(id: orderId, mayRest: true))

        case .openAlertWindow(let symbol, let positionId, let isOptionPosition):
            let arg: String
            if isOptionPosition, let positionId {
                arg = "opt:\(positionId)"
            } else if let positionId {
                arg = "pos:\(positionId)"
            } else {
                arg = symbol
            }
            openSheet("alertwin", argument: arg)
            return true

        case .buySymbol(let symbol, let optionContract):
            if let optionContract {
                return act.said(await openOrderTicket(for: optionContract, side: .buy))
            }
            return act.said(openOrderTicket(symbol: symbol, side: .buy))

        case .sellSymbol(let symbol, let optionContract):
            if let optionContract {
                return act.said(await openOrderTicket(for: optionContract, side: .sell))
            }
            return act.said(openOrderTicket(symbol: symbol, side: .sell))

        case .openSymbolOnTrade(let symbol):
            setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
            peekState.floatingOrigin = nil
            peekState.previewedOptionContract = nil
            setDisplayMode(.list, for: .trade)
            await selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            return true

        case .replayMoment(let tradeDate, let relativeMinuteET, let symbol):
            setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
            peekState.floatingOrigin = nil
            enterPeekReplay(tradeDate: tradeDate, relativeMinuteET: relativeMinuteET)
            if let symbol {
                setDisplayMode(.list, for: .trade)
                await selectSymbol(symbol, page: .trade, tradeSubView: .chart)
            }
            return true

        case .buyOrSellFillAgain(let symbol, let side, let quantity, let optionContract):
            if let optionContract {
                setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
                peekState.floatingOrigin = nil
                if let opt = optionContract.option {
                    peekState.focusedChainCursor = PeekOptionChainCursorFocus(
                        underlyingSymbol: symbol,
                        expiryCode: opt.expiry,
                        strike: opt.strike,
                        right: opt.right,
                        focusAskSide: side == .buy,
                        tradingClass: opt.tradingClass
                    )
                }
                await selectSymbol(symbol, page: .trade, tradeSubView: .optionChain)
                return true
            }
            let orderSide: OrderSide = (side == .sell) ? .sell : .buy
            return act.said(openOrderTicket(symbol: symbol, side: orderSide, menuOrderType: .limit, quantity: max(1, quantity), draftHandling: .replaceWithOrder))

        case .showOrderInPortfolio(let orderId, let symbol):
            setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
            peekState.floatingOrigin = nil
            setDisplayMode(.list, for: .portfolio)
            await navigate(to: .portfolio)
            selectPortfolioTab(.orders)
            if let orderId {
                setPortfolioOrderSymbolFilter(nil)
                // One that has ended stands under Done today.
                let hasEnded = !effectiveOpenOrders.contains { $0.id == orderId && $0.status.isWorking }
                setSelection(hasEnded ? .cancelledOrder(id: orderId) : .order(id: orderId))
            } else {
                setPortfolioOrderSymbolFilter(symbol)
            }
            return true

        case .showCancelledInPortfolio(let orderId):
            setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
            peekState.floatingOrigin = nil
            setDisplayMode(.list, for: .portfolio)
            await navigate(to: .portfolio)
            // A rejected order stands among what is done today, not among the cancelled ones.
            selectPortfolioTab(rejectedOrdersToday.contains { $0.order.id == orderId } ? .orders : .cancelled)
            setPortfolioOrderSymbolFilter(nil)
            setSelection(.cancelledOrder(id: orderId))
            return true

        case .placeCancelledAgain(let orderId, _):
            // Everything the old order had, its hours, conditions and trail too, and its own contract or its own legs.
            guard let order = endedOrder(id: orderId) else { return act.no("the order is gone") }
            let opened = await openOrderTicket(correcting: order)
            if opened, order.isCombo {
                closePeek()
            }
            return opened

        case .addOptionToStrategy(let contract):
            let gate = currentTradeGate(forSymbol: contract.symbol)
            guard gate.isAllowed else {
                raiseT16GateAlert(gate)
                return act.no()
            }
            setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
            peekState.floatingOrigin = nil
            if let opt = contract.option {
                peekState.focusedChainCursor = PeekOptionChainCursorFocus(
                    underlyingSymbol: contract.symbol,
                    expiryCode: opt.expiry,
                    strike: opt.strike,
                    right: opt.right,
                    focusAskSide: true,
                    addsLeg: true,
                    tradingClass: opt.tradingClass
                )
            }
            await selectSymbol(contract.symbol, page: .trade, tradeSubView: .optionChain)
            return true

        case .notificationPrimary(let notificationId):
            return act.said(await executeNotificationPrimaryAction(notificationId: notificationId))

        case .toggleNotificationRead(let notificationId, let markAsRead):
            await act.attempt("mark read") { try await notificationStore.markRead(id: notificationId, in: shownAccount, isRead: markAsRead) }
            await refreshT17NotificationsAndUndo()
            return true

        case .markNotificationHandled(let notificationId):
            changesOnTheWay.begin(); defer { changesOnTheWay.end() }
            await act.attempt("set handled") { try await notificationStore.setHandled(id: notificationId, in: shownAccount, isHandled: true) }
            await refreshT17NotificationsAndUndo()
            return true

        case .deleteNotification(let notificationId):
            setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
            peekState.floatingOrigin = nil
            changesOnTheWay.begin(); defer { changesOnTheWay.end() }
            await act.attempt("dismiss") { try await notificationStore.dismiss(id: notificationId, in: shownAccount) }
            await refreshT17NotificationsAndUndo()
            return true

        case .openPositionsAsCharts(_, let symbols):
            return act.said(await openSelectedPositionsAsChartsSet(symbols: symbols))

        case .editAlert(let alertId):
            await performAlertRowCommand(.edit, onAlert: alertId)
            return true

        case .toggleAlertEnabled(let alertId, let isEnabled):
            await performAlertRowCommand(.setOn(isEnabled), onAlert: alertId)
            return true

        case .deleteAlert(let alertId):
            await performAlertRowCommand(.delete, onAlert: alertId)
            return true

        case .showSymbolInPeek(let rawSymbol):
            let sym = PeekBuildContext.normalized(rawSymbol)
            peekState.previewedOptionContract = nil
            let sel: WorkspaceSelection = isPeekIndex(sym) ? .index(sym) : .symbol(sym)
            if navigation.page == .trade || navigation.page == .charts {
                await selectSymbol(sym)
            }
            setSelection(sel)
            rememberSelectionPlace()
            return true

        case .openPortfolio:
            setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
            peekState.floatingOrigin = nil
            await navigate(to: .portfolio)
            return true
        }
    }

    // MARK: - Private Peek Resolution, Walk, & Action Helpers

    /// The fills of today, as they are known at the moment on show, on History all of them; the latest first.
    internal func resolvedAllExecutionsForPeek() -> [OrderExecution] {
        var seenExecIds = Set<String>()
        return (navigation.page == .history ? historyFills : shownFills).filter { seenExecIds.insert($0.execId).inserted }.sorted { $0.timestamp > $1.timestamp }
    }

    /// Whether the open preview panel does something with a key; the chain below then leaves it alone.
    public static func isPanelKey(_ event: KeyInputEvent) -> Bool {
        guard event.modifiers.isEmpty else { return false }
        switch event.key {
        case .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .return: return true
        case .character(let text): return ["b", "s"].contains(text.lowercased())
        default: return false
        }
    }

    /// The single contract to preview. The one of the chain counts only while that chain is on the page.
    public var optionPreview: Contract? {
        guard let contract = peekState.previewedOptionContract, contract.kind == .option else { return nil }
        let isChainShown = navigation.page == .trade && navigation.tradeSubView == .optionChain
            && navigation.activeSymbol == contract.symbol
        return isChainShown || !peekState.isPreviewOfChain ? contract : nil
    }

    internal func resolvePeekTarget(
        positions: [Position],
        openOrders: [Order],
        completedOrders: [CompletedOrder],
        executions: [OrderExecution]
    ) -> PeekResolvedTarget {
        let navSym = navigation.activeSymbol

        // 1. Explicit single Option Contract preview (`Kind 7`)
        if let contract = optionPreview {
            return .optionContract(contract)
        }

        // 2. What the page in front and its tab show (`PeekSelection.swift`).
        let effectiveSel = previewSelection

        // 3. Multi-selected positions (`Kind 11`, `Q-Peek.src.html` line 599): 2+ positions selected together on `Portfolio › Positions` (`List`).
        if navigation.page == .portfolio,
           navigation.portfolioDisplayMode == .list,
           portfolioState.activeTab == .positions,
           multiSelectedPositionIds.count >= 2,
           case .position(let selId) = effectiveSel,
           multiSelectedPositionIds.contains(selId) {
            let validPositions = multiSelectedPositionIds.compactMap { id in
                positions.first(where: { $0.id == id })
            }
            if validPositions.count >= 2 {
                var syms: [String] = []
                for p in validPositions where !syms.contains(p.contract.symbol) {
                    syms.append(p.contract.symbol)
                }
                return .severalPositions(ids: validPositions.map(\.id), symbols: syms)
            }
        }

        let isTradeOrCharts = (navigation.page == .trade || navigation.page == .charts)
        let isFromBell = isBellPreviewActive
        let keepPinned = overlays.isPeekOpen
            && peekState.pinnedPreviewSelection != nil
            && effectiveSel == peekState.pinnedPreviewSelection

        switch effectiveSel {
        case .position(let id):
            if let pos = positions.first(where: { $0.id == id }) {
                // On Trade / Charts, a Portfolio position row is not on screen: preview `navSym` (`Q-Peek.src.html` line 595),
                // unless an already-open Space preview is pinned across the page switch (`A225`, `ROW-BUTTONS.md` §5.8).
                if isTradeOrCharts && !isFromBell && !keepPinned {
                    return resolveSymbolOrIndexTarget(navSym)
                }
                if pos.contract.kind == .option {
                    return .optionPosition(id: pos.id, underlyingSymbol: pos.contract.symbol)
                }
                return .stockPosition(id: pos.id, symbol: pos.contract.symbol)
            }

        case .order(let id):
            if let ord = openOrders.first(where: { $0.id == id }) {
                if isTradeOrCharts && !keepPinned && ord.contract.symbol != navSym {
                    return resolveSymbolOrIndexTarget(navSym)
                }
                return .workingOrder(id: ord.id, symbol: ord.contract.symbol)
            }
            // A row of `Done Today` may name an order that was rejected.
            if let comp = completedOrders.first(where: { $0.order.id == id }),
               !isTradeOrCharts || keepPinned || comp.order.contract.symbol == navSym {
                return .cancelledOrder(id: comp.id, symbol: comp.order.contract.symbol)
            }

        case .fill(let id):
            if let exec = executions.first(where: { $0.id == id || $0.execId == id }) {
                if isTradeOrCharts && !keepPinned && exec.contract.symbol != navSym {
                    return resolveSymbolOrIndexTarget(navSym)
                }
                return .fill(id: exec.id, symbol: exec.contract.symbol)
            }

        case .cancelledOrder(let id):
            if let comp = completedOrders.first(where: { $0.id == id || $0.order.id == id }) {
                if isTradeOrCharts && !keepPinned && comp.order.contract.symbol != navSym {
                    return resolveSymbolOrIndexTarget(navSym)
                }
                return .cancelledOrder(id: comp.id, symbol: comp.order.contract.symbol)
            }

        case .notification(let id):
            if let entry = notificationEntries.first(where: { $0.id == id }) {
                let sym = entry.item.symbol ?? navSym
                if isTradeOrCharts && !isFromBell && !keepPinned && entry.item.symbol != navSym {
                    return resolveSymbolOrIndexTarget(navSym)
                }
                return .notification(id: entry.id, chartSymbol: sym)
            }

        case .index(let sym):
            return .index(PeekBuildContext.normalized(sym))

        case .symbol(let sym):
            return resolveSymbolOrIndexTarget(sym)

        case .alert(let id):
            if let rule = alertEngineState.rules.first(where: { $0.id == id }) {
                let sym = rule.subject.underlyingSymbol
                if isTradeOrCharts && !isFromBell && !keepPinned && sym != navSym {
                    return resolveSymbolOrIndexTarget(navSym)
                }
                return .alert(id: rule.id, symbol: sym)
            }

        case .tradeDay(let rawId):
            if let date = peekTradeDate(from: rawId) {
                return .tradingDay(date)
            }

        case .trade(let id):
            if let trade = tradeHistory.trade(id) { return .trade(trade) }

        case .timelineEvent, .none:
            break
        }

        // What was selected is gone and IB has not said yet what became of it: its own stock, never another.
        if !isTradeOrCharts, let departedSelection, departedSelection.selection == effectiveSel {
            return departedSelection.contract.kind == .option
                ? .optionContract(departedSelection.contract)
                : resolveSymbolOrIndexTarget(departedSelection.contract.symbol)
        }
        return resolveSymbolOrIndexTarget(navSym)
    }

    private func resolveSymbolOrIndexTarget(_ rawSymbol: String) -> PeekResolvedTarget {
        let symbol = PeekBuildContext.normalized(rawSymbol)
        return isPeekIndex(symbol) ? .index(symbol) : .symbol(symbol)
    }

    /// An index is only looked at. What a symbol is, IB says with its contract.
    func isPeekIndex(_ symbol: String) -> Bool {
        market.knownContract(symbol)?.kind == .index
    }

    private func currentVisiblePortfolioPositionIds() -> [String] {
        let projection = PortfolioCalculator.projectPositions(
            rows: currentPortfolioPositionRows(),
            filter: portfolioState.assetFilter,
            sort: isWhatIfOpen ? nil : portfolioState.sort,
            heldGroupOrder: nil,
            valueOf: columnValue
        )
        return projection.rows.map(\.id)
    }

    private func currentActiveWatchlistSymbols() -> [String] {
        let activeList = watchlists.first(where: { $0.id == selectedWatchlistId }) ?? watchlists.first
        guard let activeList else { return [] }
        if activeList.id == WatchlistSet.automaticAllId {
            var seen = Set<String>()
            var union: [String] = []
            for list in watchlists where !list.isAutomatic && list.scannerCode == nil {
                for sym in list.symbols where seen.insert(sym).inserted {
                    union.append(sym)
                }
            }
            for pos in effectivePositions where seen.insert(pos.contract.symbol).inserted {
                union.append(pos.contract.symbol)
            }
            return union
        }
        if activeList.id == WatchlistSet.automaticHeldId {
            var seen = Set<String>()
            return effectivePositions.compactMap { pos in
                seen.insert(pos.contract.symbol).inserted ? pos.contract.symbol : nil
            }
        }
        if activeList.id == WatchlistSet.automaticWithAlertsId {
            var seen = Set<String>()
            return alertEngineState.rules.compactMap { rule in
                guard rule.isEnabled, let sym = rule.subject.underlyingSymbol else { return nil }
                return seen.insert(sym).inserted ? sym : nil
            }
        }
        return activeList.symbols
    }

    struct GalleryTileWalkEntry {
        let selection: WorkspaceSelection
        let symbols: [String]
        let memberSelections: Set<WorkspaceSelection>
    }

    func currentGalleryTileEntries() -> [GalleryTileWalkEntry] {
        if navigation.page == .portfolio {
            switch portfolioState.activeTab {
            case .positions:
                let projection = PortfolioCalculator.projectPositions(
                    rows: currentPortfolioPositionRows(),
                    filter: portfolioState.assetFilter,
                    sort: portfolioState.sort,
                    heldGroupOrder: nil,
                    valueOf: columnValue
                )
                return projection.groups.compactMap { grp in
                    let main = grp.rows.first(where: { $0.position.contract.kind != .option }) ?? grp.rows.first
                    guard let main else { return nil }
                    let memberSet = Set(grp.rows.map { WorkspaceSelection.position(id: $0.id) })
                    return GalleryTileWalkEntry(
                        selection: .position(id: main.id),
                        symbols: [grp.underlyingSymbol],
                        memberSelections: memberSet
                    )
                }
            case .orders:
                let filterSym = portfolioState.orderSymbolFilter
                return effectiveOpenOrders
                    .filter { $0.status.isWorking && (filterSym == nil || $0.contract.symbol == filterSym) }
                    .map { ord in
                        let sel = WorkspaceSelection.order(id: ord.id)
                        return GalleryTileWalkEntry(selection: sel, symbols: [ord.contract.symbol], memberSelections: [sel])
                    }
            case .filled:
                let grouped = Dictionary(grouping: resolvedAllExecutionsForPeek()) { SessionSchedule.usEquities.tradeDate(at: $0.timestamp) }
                return grouped.keys.sorted(by: >).compactMap { date in
                    guard let fills = grouped[date], !fills.isEmpty else { return nil }
                    let daySel = WorkspaceSelection.tradeDay(id: Self.peekTradeDayId(date))
                    var members: Set<WorkspaceSelection> = [daySel]
                    var syms: [String] = []
                    for f in fills {
                        members.insert(.fill(id: f.id))
                        if !syms.contains(f.contract.symbol) {
                            syms.append(f.contract.symbol)
                        }
                    }
                    return GalleryTileWalkEntry(selection: daySel, symbols: syms, memberSelections: members)
                }
            case .cancelled:
                return effectiveCompletedOrders
                    .filter { $0.outcome == .cancelled || $0.outcome == .expired }
                    .map { comp in
                        let sel = WorkspaceSelection.cancelledOrder(id: comp.id)
                        return GalleryTileWalkEntry(
                            selection: sel,
                            symbols: [comp.order.contract.symbol],
                            memberSelections: [sel, .cancelledOrder(id: comp.order.id)]
                        )
                    }
            }
        }
        return currentActiveWatchlistSymbols().map { sym in
            let sel: WorkspaceSelection = isPeekIndex(sym)
                ? .index(sym)
                : .symbol(sym)
            return GalleryTileWalkEntry(selection: sel, symbols: [sym], memberSelections: [sel])
        }
    }

    /// An index of the list on show is a tile like the others.
    private func isPeekTileInFront(_ selection: WorkspaceSelection) -> Bool {
        navigation.activeDisplayMode == .gallery && currentGalleryTileEntries().contains { $0.memberSelections.contains(selection) }
    }

    private func snapSelectionToGalleryTileIfNeeded() {
        guard navigation.activeDisplayMode == .gallery else { return }
        let tiles = currentGalleryTileEntries()
        guard !tiles.isEmpty else { return }
        if let sel = selectionOfPeekTile, tiles.contains(where: { $0.memberSelections.contains(sel) }) {
            return
        }
        let targetSym = effectiveTradeSymbol
        let matched = tiles.first(where: { $0.symbols.contains(targetSym) })
        if matched == nil, navigation.page == .portfolio, case .symbol? = previewSelection {
            // A stock chosen in the sidebar beside the tiles.
            return
        }
        setSelection((matched ?? tiles[0]).selection)
    }

    private func walkGalleryTilesForPeek(key: PeekWalkKey, windowWidth: Double) -> Bool {
        let tiles = currentGalleryTileEntries()
        guard !tiles.isEmpty else { return false }
        let vm = peekPanelViewModel(windowWidth: windowWidth)
        let cols = max(1, vm.layout.galleryColumnCount)
        let count = tiles.count
        let wasIdx = selectionOfPeekTile.flatMap { sel in
            tiles.firstIndex(where: { $0.memberSelections.contains(sel) })
        }

        let nextIdx: Int
        if let i = wasIdx {
            switch key {
            case .right:
                nextIdx = min(count - 1, i + 1)
            case .left:
                nextIdx = max(0, i - 1)
            case .down:
                if i + cols < count {
                    nextIdx = i + cols
                } else if (i / cols) < ((count - 1) / cols) {
                    // Finder incomplete-last-row rule (`PANEL.md` R3, `Q-Peek.src.html` line 662)
                    nextIdx = count - 1
                } else {
                    nextIdx = i
                }
            case .up:
                nextIdx = (i - cols >= 0) ? (i - cols) : i
            }
        } else {
            let sym = vm.target.primarySymbol ?? navigation.activeSymbol
            nextIdx = tiles.firstIndex(where: { $0.symbols.contains(sym) }) ?? 0
        }

        if wasIdx != nextIdx {
            peekState.previewedOptionContract = nil
            setSelection(tiles[nextIdx].selection)
        }
        return true
    }

    private func stepLinearSequenceForPeek(delta: Int) -> Bool {
        let sequence = currentLinearSequenceForPeek()
        guard !sequence.isEmpty else { return false }

        let hasRows = (navigation.page == .portfolio || navigation.page == .history)
        let activeSel: WorkspaceSelection? = hasRows ? markedSelection : previewSelection

        let currentMatchIndex: Int? = {
            guard let sel = activeSel else { return nil }
            if let exact = sequence.firstIndex(of: sel) {
                return exact
            }
            if case .cancelledOrder(let cid) = sel {
                return sequence.firstIndex { cand in
                    if case .cancelledOrder(let otherId) = cand,
                       let comp = effectiveCompletedOrders.first(where: { $0.id == otherId || $0.order.id == otherId }) {
                        return comp.id == cid || comp.order.id == cid
                    }
                    return false
                }
            }
            return nil
        }()

        guard let idx = currentMatchIndex else {
            if hasRows {
                peekState.previewedOptionContract = nil
                setSelection(delta > 0 ? sequence[0] : sequence[sequence.count - 1])
                return true
            }
            guard overlays.isPeekOpen else { return false }
            let shownRow = shownNotificationEntry.map { WorkspaceSelection.notification(id: $0.id) }
            let fallbackSym = previewSelection.flatMap(symbolOfSelection) ?? navigation.activeSymbol
            let matched = sequence.first { $0 == shownRow }
                ?? sequence.first { symbolOfSelection($0) == fallbackSym }
                ?? sequence.first { symbolOfSelection($0) == navigation.activeSymbol }
                ?? sequence[0]
            peekState.previewedOptionContract = nil
            // INVARIANT R4: `setSelection` never marks a notification read and never changes `navigation.activeSymbol`!
            setSelection(matched)
            return true
        }

        let nextIdx = idx + delta
        guard sequence.indices.contains(nextIdx) else {
            return true
        }
        peekState.previewedOptionContract = nil
        // INVARIANT R4: Pure `setSelection` preserves `NotificationItem.isUnread` and `Trade`'s `navigation.activeSymbol`!
        setSelection(sequence[nextIdx])
        return true
    }

    private func currentLinearSequenceForPeek() -> [WorkspaceSelection] {
        let shown = previewSelection
        if case .alert = shown, navigation.page != .trade, navigation.page != .charts {
            return currentAlertRulesForPeek().map { .alert(id: $0.id) }
        }
        if navigation.page == .notifications || {
            if case .notification = shown { return true }
            return false
        }() {
            let listed = navigation.page == .notifications ? listedNotificationEntries : notificationEntries
            return listed.map { .notification(id: $0.id) }
        }

        let isSymbolSelection: Bool = {
            if case .symbol = shown { return true }
            return navigation.page == .trade || navigation.page == .charts
        }()
        if isSymbolSelection {
            let syms = currentActiveWatchlistSymbols()
            return syms.map { sym in
                isPeekIndex(sym) ? .index(sym) : .symbol(sym)
            }
        }

        if navigation.page == .history { return tradeHistory.rowSelections(localizer: localizer) }
        guard navigation.page == .portfolio, navigation.portfolioDisplayMode == .list else {
            return []
        }
        return currentPortfolioRowsForPeek()
    }

    /// The rows of the tab of Portfolio as its table draws them.
    func currentPortfolioRowsForPeek() -> [WorkspaceSelection] {
        switch portfolioState.activeTab {
        case .positions:
            return currentVisiblePortfolioPositionIds().map { .position(id: $0) }
        case .orders:
            let filterSym = portfolioState.orderSymbolFilter
            let working = effectiveOpenOrders
                .filter { $0.status.isWorking && (filterSym == nil || $0.contract.symbol == filterSym) }
                .map { WorkspaceSelection.order(id: $0.id) }
            let doneFills = resolvedAllExecutionsForPeek()
                .filter {
                    SessionSchedule.usEquities.tradeDate(at: $0.timestamp) == currentReferenceTradeDate()
                        && (filterSym == nil || $0.contract.symbol == filterSym)
                }
                .map { (at: $0.timestamp, item: WorkspaceSelection.fill(id: $0.id)) }
            let doneCancelled = (effectiveCompletedOrders.filter { $0.outcome == .cancelled || $0.outcome == .expired } + rejectedOrdersToday)
                .filter { filterSym == nil || $0.order.contract.symbol == filterSym }
                .map { (at: $0.completedAt ?? clock.now, item: WorkspaceSelection.cancelledOrder(id: $0.id)) }
            // As the table draws them: what was done today, the latest first.
            return working + (doneFills + doneCancelled).sorted { $0.at > $1.at }.map(\.item)
        case .filled:
            return resolvedAllExecutionsForPeek().map { .fill(id: $0.id) }
        case .cancelled:
            return effectiveCompletedOrders
                .filter { $0.outcome == .cancelled || $0.outcome == .expired }
                .map { .cancelledOrder(id: $0.id) }
        }
    }

    func symbolOfSelection(_ sel: WorkspaceSelection) -> String? {
        switch sel {
        case .position(let id):
            return effectivePositions.first(where: { $0.id == id })?.contract.symbol
        case .order(let id):
            return effectiveOpenOrders.first(where: { $0.id == id })?.contract.symbol
        case .fill(let id):
            return resolvedAllExecutionsForPeek().first(where: { $0.id == id || $0.execId == id })?.contract.symbol
        case .cancelledOrder(let id):
            return effectiveCompletedOrders.first(where: { $0.id == id || $0.order.id == id })?.order.contract.symbol
        case .symbol(let s), .index(let s):
            return s
        case .notification(let id):
            return notificationEntries.first(where: { $0.id == id })?.item.symbol
        case .alert(let id):
            return alertEngineState.rules.first(where: { $0.id == id })?.subject.underlyingSymbol
        case .trade(let id):
            return id.symbol
        case .tradeDay, .timelineEvent:
            return nil
        }
    }

    private func stepMarketStripIndex(currentSymbol: String, delta: Int) -> Bool {
        let pool = settings.marketStripSymbols.filter(isPeekIndex)
        guard let idx = pool.firstIndex(of: currentSymbol) else { return false }
        let clamped = min(max(0, idx + delta), pool.count - 1)
        if clamped != idx {
            setSelection(.index(pool[clamped]))
        }
        return true
    }

    private func stepOptionChainContract(contract: Contract, option: OptionSpec, key: PeekWalkKey) -> Bool {
        // As long as the chain has not arrived there is no next strike; the panel stays on this contract.
        let rows = market.chain(contract.symbol, expiry: option.expiry).value?.chain.rows ?? []
        guard !rows.isEmpty else { return true }
        let curRowIdx = market.chain(contract.symbol, expiry: option.expiry).value?.chain.index(of: contract)
            ?? rows.firstIndex(where: { abs($0.strike - option.strike) < 1e-6 }) ?? 0
        var nextRowIdx = curRowIdx
        var nextRight = option.right
        switch key {
        case .up:
            nextRowIdx = max(0, curRowIdx - 1)
        case .down:
            nextRowIdx = min(rows.count - 1, curRowIdx + 1)
        case .left:
            nextRight = .call
        case .right:
            nextRight = .put
        }
        let nextRow = rows[nextRowIdx]
        // The broker named the contracts of the row: an adjusted one is not made up from its strike.
        if nextRow.callContract != nil || nextRow.putContract != nil {
            if let next = nextRow.contract(nextRight), next.id != contract.id { previewOptionContract(next) }
            return true
        }
        let nextStrike = nextRow.strike
        guard nextStrike != option.strike || nextRight != option.right else {
            return true
        }
        if let nextContract = try? Contract.option(
            underlying: contract.symbol,
            expiry: option.expiry,
            strike: nextStrike,
            right: nextRight,
            multiplier: contract.multiplier,
            exchange: contract.exchange,
            tradingClass: option.tradingClass,
            minTick: contract.minTick,
            tradingHours: contract.tradingHours,
            liquidHours: contract.liquidHours
        ) {
            previewOptionContract(market.knownContract(id: nextContract.id) ?? nextContract)
        }
        return true
    }

    private func openCustomPeekOrderDraft(
        contract: Contract?,
        rawSymbol: String,
        side: OrderSide,
        orderType: String,
        quantity: Int,
        limitPrice: Double?,
        stopPrice: Double?,
        tif: TimeInForce
    ) async -> Bool {
        let gate = currentTradeGate(forSymbol: rawSymbol)
        guard gate.isAllowed else {
            raiseT16GateAlert(gate)
            return false
        }
        guard let resolvedContract = contract ?? market.knownContract(rawSymbol) ?? (try? Contract.stock(rawSymbol)),
              resolvedContract.kind != .index else {
            return false
        }
        let upperType = orderType.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let q = quote(for: resolvedContract)
        let fallbackPx = (side == .buy) ? (q?.ask ?? q?.last) : (q?.bid ?? q?.last)
        let resolvedLimit: Double? = (upperType == "LMT" || upperType == "LOC" || upperType == "STP LMT" || upperType == "LIT")
            ? (limitPrice ?? fallbackPx)
            : limitPrice
        let resolvedStop: Double? = (upperType == "STP" || upperType == "STP LMT" || upperType == "MIT" || upperType == "LIT")
            ? (stopPrice ?? fallbackPx)
            : stopPrice

        let draft = OrderDraft(
            contract: resolvedContract,
            side: side,
            orderType: upperType,
            sizeMode: .shares,
            quantity: max(1, quantity),
            riskDollars: settings.riskPerTrade(in: shownAccount),
            limitPrice: resolvedLimit,
            stopPrice: resolvedStop,
            tif: tif,
            tradingHours: OrderDraft.resolvedDefaultHours(settings.defaultTradingHours, for: resolvedContract, schedule: orderSchedule(of: resolvedContract)),
            isTouched: true,
            proposedPrices: Set([limitPrice == nil ? .limit : nil, stopPrice == nil ? .stop : nil].compactMap(\.self))
        ).onPriceSteps(rule: priceRule(of: resolvedContract))
        return await openOrderTicket(proposing: draft)
    }

    private func executeNotificationPrimaryAction(notificationId: String) async -> Bool {
        guard let entry = notificationEntries.first(where: { $0.id == notificationId }) else {
            return false
        }
        let n = entry.item
        setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
        peekState.floatingOrigin = nil
        setSelection(.notification(id: n.id))

        // 1. A rejected stop of which only the title is left opens the order window with that stop. The order of today's rejection
        // stands under Orders, and its button leads there.
        if n.kind == .reject,
           n.destination != NotificationDestination.orders.rawValue,
           let sym = n.symbol,
           let parsed = RejectedStop(notificationTitle: n.title) {
            await log.attempt("mark read") { try await notificationStore.markRead(id: n.id, in: shownAccount, isRead: true) }
            await refreshT17NotificationsAndUndo()
            return await openCustomPeekOrderDraft(
                contract: market.knownContract(sym),
                rawSymbol: sym,
                side: parsed.side,
                orderType: "STP",
                quantity: parsed.quantity,
                limitPrice: nil,
                stopPrice: parsed.stopPrice,
                tif: .gtc
            )
        }

        guard !n.destination.isEmpty, n.destination != "none" else {
            return false
        }

        await log.attempt("mark read") { try await notificationStore.markRead(id: n.id, in: shownAccount, isRead: true) }
        await refreshT17NotificationsAndUndo()

        switch n.destination {
        case "orders":
            setDisplayMode(.list, for: .portfolio)
            await navigate(to: .portfolio)
            selectPortfolioTab(.orders)
            setPortfolioOrderSymbolFilter(nil)
            if let row = rowOfOrder(named: n) { setSelection(row) }
            return true

        case "filled":
            setDisplayMode(.list, for: .portfolio)
            await navigate(to: .portfolio)
            selectPortfolioTab(.filled)
            if let sym = n.symbol,
               let latestFill = resolvedAllExecutionsForPeek().first(where: { $0.contract.symbol == sym }) {
                setSelection(.fill(id: latestFill.id))
            }
            return true

        case NotificationDestination.positions.rawValue:
            await showPosition(namedBy: n)
            return true

        case NotificationDestination.dataBudget.rawValue:
            openSettings(pane: .dataBudget)
            return true

        case NotificationDestination.about.rawValue:
            openSettings(pane: .about)
            return true

        case "chain":
            if let sym = n.symbol {
                await openOptionChain(of: sym, at: optionContract(named: n))
                return true
            }
            return false

        case "chart":
            if let sym = n.symbol {
                setDisplayMode(.list, for: .trade)
                await selectSymbol(sym, page: .trade, tradeSubView: .chart)
                return true
            }
            return false

        default:
            await navigate(to: .notifications)
            setSelection(.notification(id: n.id))
            return true
        }
    }

    private func openSelectedPositionsAsChartsSet(symbols rawSymbols: [String]) async -> Bool {
        var cleanSymbols: [String] = []
        for sym in rawSymbols {
            let norm = (try? Contract.normalizeUSSymbol(sym)) ?? sym.uppercased()
            if !cleanSymbols.contains(norm) {
                cleanSymbols.append(norm)
            }
        }
        let cappedSymbols = Array(cleanSymbols.prefix(16))

        setT17PeekOverlayFlags(isOpen: false, isFloating: false, isMoreMenuOpen: false)
        peekState.floatingOrigin = nil
        setT17MultiSelectedPositionIds([])

        guard !cappedSymbols.isEmpty else {
            await navigate(to: .charts)
            return true
        }

        // Reuse an existing non-automatic user list with the exact same symbol set, else create `"Selected positions"` (undoable via `WatchlistStore`, `Q-Peek.src.html` `PK.charts`).
        let targetSet = Set(cappedSymbols)
        var matchedList = watchlists.first { list in
            !list.isAutomatic
                && list.scannerCode == nil
                && list.symbols.count == cappedSymbols.count
                && Set(list.symbols) == targetSet
        }

        if matchedList == nil {
            let listName = localizer.string("peek.several.selectedPositionsListName")
            changesOnTheWay.begin(); defer { changesOnTheWay.end() }
            if let created = (await log.attempt("create list") { try await watchlistStore.createList(name: listName, symbols: cappedSymbols) }) {
                await refreshT16UndoAndWatchlists()
                matchedList = created
            }
        }

        if let list = matchedList {
            await log.attempt("select list") { try await watchlistStore.selectList(id: list.id) }
            await refreshT16UndoAndWatchlists()
            chartsGridState.activeSetId = list.id
            chartsGridState.isSetChosen = true
            letGoOfChartsLens()
        }

        await navigate(to: .charts)
        return true
    }
}
