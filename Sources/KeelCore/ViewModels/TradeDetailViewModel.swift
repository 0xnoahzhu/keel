import Foundation
import KeelDomain
import KeelStorage
import KeelSimulate

// MARK: - Trade Detail Tabs & Workspace State

/// The 4 tabs of the lower `Trade` details pane (`detail.js` `TABS`, `FEATURE-SPEC.md` §3).
public enum TradeDetailTabId: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case book
    case news
    case facts
    case activity

    public var id: String { rawValue }

    public func localizedTitle(using localizer: Localizer) -> String {
        switch self {
        case .book: return localizer.string("detail.tab.book")
        case .news: return localizer.string("detail.tab.news")
        case .facts: return localizer.string("detail.tab.facts")
        case .activity: return localizer.string("detail.tab.activity")
        }
    }
}

/// Mutable state slice for the lower `Trade` details pane (`KeelStore.tradeDetailState`).
public struct TradeDetailWorkspaceState: Sendable, Hashable, Codable {
    public var activeTab: TradeDetailTabId
    public var openArticleId: String?
    public var loadedArticle: NewsArticleBody?
    public var selectedNewsProviderCode: String?
    public var readArticleIds: Set<String>
    public var selectedHeadlineId: String?
    public var flashedBookLevelKey: String?
    public var isTapeHovered: Bool
    public var pausedTapeSymbol: String?
    public var pausedTapeTick: Int?
    public var pausedTapePrints: [TradePrint]?
    public var pausedTapeQuote: Quote?
    public var pausedLivePrintBaselineCount: Int

    public init(
        activeTab: TradeDetailTabId = .book,
        openArticleId: String? = nil,
        loadedArticle: NewsArticleBody? = nil,
        selectedNewsProviderCode: String? = nil,
        readArticleIds: Set<String> = [],
        selectedHeadlineId: String? = nil,
        flashedBookLevelKey: String? = nil,
        isTapeHovered: Bool = false,
        pausedTapeSymbol: String? = nil,
        pausedTapeTick: Int? = nil,
        pausedTapePrints: [TradePrint]? = nil,
        pausedTapeQuote: Quote? = nil,
        pausedLivePrintBaselineCount: Int = 0
    ) {
        self.activeTab = activeTab
        self.openArticleId = openArticleId
        self.loadedArticle = loadedArticle
        self.selectedNewsProviderCode = selectedNewsProviderCode
        self.readArticleIds = readArticleIds
        self.selectedHeadlineId = selectedHeadlineId
        self.flashedBookLevelKey = flashedBookLevelKey
        self.isTapeHovered = isTapeHovered
        self.pausedTapeSymbol = pausedTapeSymbol
        self.pausedTapeTick = pausedTapeTick
        self.pausedTapePrints = pausedTapePrints
        self.pausedTapeQuote = pausedTapeQuote
        self.pausedLivePrintBaselineCount = pausedLivePrintBaselineCount
    }
}

// MARK: - Book, Tape, News, Facts, & Activity Presentation Models

public struct TradeDetailTabButtonViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: TradeDetailTabId
    public let title: String
    public let isSelected: Bool
}

/// Single ask or bid rung in the SMART order book ladder (`detail.js` `lv`).
///
/// Clicking a rung sets the limit price in `OrderDraft` (or opens the ticket at that limit price) without ever sending an order.
public struct TradeOrderBookRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public enum Side: String, Sendable, Hashable, Codable {
        case ask = "a"
        case bid = "b"
    }

    public let id: String
    public let side: Side
    public let price: Double
    public let priceText: String
    public let size: Int
    public let sizeText: String
    public let cumulativeSize: Int
    public let barWidthPercent: Int
    public let venueCode: String
    public let venueName: String
    public let isFlashing: Bool
    public let isInteractive: Bool
    public let tooltip: String
}

/// Footer status line underneath the SMART order book ladder (`venues`, `subscription`, `budget`).
public struct TradeOrderBookFooterLineViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let text: String
    public let tooltip: String
}

/// Order Book (`Book`) half of the `Book` tab (`detail.js` `book`, `ChartGeometry.depth`).
public struct TradeOrderBookViewModel: Sendable, Hashable, Codable {
    public let isSideBySideWideLayout: Bool
    public let isFullDepthSubscribed: Bool
    public let isDelayed: Bool
    public let isUnavailable: Bool
    public let unavailableMessage: String?
    public let bannerNotes: [String]
    public let asksTop: [TradeOrderBookRowViewModel]
    public let bids: [TradeOrderBookRowViewModel]
    public let spreadText: String?
    public let footerLines: [TradeOrderBookFooterLineViewModel]
}

/// Single trade print row in the Time & Sales tape (`detail.js` `tape.rows`).
public struct TradeTapePrintRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let timeText: String
    public let price: Double
    public let priceWithGlyphText: String
    public let sideGlyph: String
    public let sideWord: String
    public let tone: SemanticValueTone
    public let colorRole: SemanticColorRole
    public let size: Int
    public let sizeText: String
    public let venueName: String
    public let tooltip: String
}

/// Time & Sales (`Tape`) half of the `Book` tab, supporting hover pause & queued-print counting (`detail.js` `tape`, `PLAN.md` §2 T16).
public struct TradeTapeViewModel: Sendable, Hashable, Codable {
    public let isPausedOnHover: Bool
    public let caption: String
    public let queuedPrintsCount: Int
    public let isHalted: Bool
    public let isDelayed: Bool
    public let isUnavailable: Bool
    public let unavailableMessage: String?
    public let bannerNotes: [String]
    public let rows: [TradeTapePrintRowViewModel]
}

/// News provider filter pill (`All`, `Briefing.com`, `Briefing.com Analyst Actions`, `Dow Jones`).
public struct TradeNewsProviderFilterViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let providerCode: String?
    public let title: String
    public let isSelected: Bool
}

/// Single headline row in the `News` tab (`{A:...}!` IB wire metadata stripped; `GATEWAY-FACTS.md`, `detail.js` `news`).
public struct TradeNewsHeadlineRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let articleId: String
    public let providerCode: String
    public let providerName: String
    public let cleanHeadline: String
    public let metadataLine: String
    public let dayOffset: Int
    public let minuteET: Int
    public let isRead: Bool
    public let isSelected: Bool
    public let directlyMentionsSymbol: Bool
}

/// Full article reader inside the `News` tab (`detail.js` `reader`).
public struct TradeNewsArticleReaderViewModel: Sendable, Hashable, Codable {
    public let id: String
    public let providerCode: String
    public let providerName: String
    public let cleanHeadline: String
    public let metadataLine: String
    public let relatedSymbolsLine: String
    public let paragraphs: [String]
    public let dayOffset: Int
    public let minuteET: Int
}

/// IB system or exchange bulletin surfaced in the `News` tab (`NewsAndScannerDataset.bulletins` / `liveBulletins`).
public struct TradeBulletinViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let kind: ExchangeBulletinKind
    public let title: String
    public let body: String
    public let timestampLabel: String
}

/// Complete `News` tab presentation model (`detail.js` `news`).
public struct TradeNewsViewModel: Sendable, Hashable, Codable {
    public let caption: String
    public let providerFilters: [TradeNewsProviderFilterViewModel]
    public let selectedProviderCode: String?
    public let headlines: [TradeNewsHeadlineRowViewModel]
    public let openArticle: TradeNewsArticleReaderViewModel?
    public let bulletins: [TradeBulletinViewModel]
    public let emptyMessage: String?
}

/// Single key-value row in a `Facts` section (`detail.js` `KDT.facts`).
public struct TradeFactRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let label: String
    public let value: String
    public let tooltip: String
    public let isWarning: Bool
    public let isCurrentSessionNow: Bool
    public let badgeTag: String?
    public let is52WeekRangeBar: Bool
    public let rangeLowLabel: String?
    public let rangeHighLabel: String?
    public let rangeMarkPercent: Double?
    public let linkedSymbol: String?
}

/// Titled group of rows in the `Facts` tab (`Your account`, `Contract`, `Price`, `Volume`, `Volatility`, `Events`, `Short selling`, `Auction`, `Today’s trading hours (from IBKR)`, `Listing`).
public struct TradeFactSectionViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let title: String
    public let rows: [TradeFactRowViewModel]
}

/// Complete `Facts` tab presentation model, pairing IB contract facts with the contract's `CoverageBar` (`detail.js` `facts`, `hours.js`).
public struct TradeFactsViewModel: Sendable, Hashable, Codable {
    public let sections: [TradeFactSectionViewModel]
    public let tradingHoursCoverageBar: CoverageBar
    public let bannerNotes: [String]
}

/// Single chronological event row in the `Activity` tab (`Order`, `Rejected`, `Fill`, `Cancelled`, `Alert`, `Notice`; `detail.js` `KDT.activity`).
public struct TradeActivityRowViewModel: Sendable, Hashable, Codable, Identifiable {
    public enum Kind: String, Sendable, Hashable, Codable {
        case order
        case fill
        case cancelled
        case alert
        case notification
    }

    public let id: String
    public let referenceId: String
    public let kind: Kind
    public let timeLabel: String
    public let kindWord: String
    public let summaryText: String
    public let sourceLabel: String
    public let tooltip: String
    public let dayOffset: Int
    public let minuteET: Int?
    public let canReplayMoment: Bool
    public let selectionTarget: WorkspaceSelection
    public let isSelected: Bool
}

/// Trade-date section in the `Activity` tab (`8:00 PM` ET trade-date roll).
public struct TradeActivityDayGroupViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let tradeDayOffset: Int
    public let title: String
    public let rows: [TradeActivityRowViewModel]
}

/// Complete `Activity` tab presentation model (`detail.js` `activity`).
public struct TradeActivityViewModel: Sendable, Hashable, Codable {
    public let dayGroups: [TradeActivityDayGroupViewModel]
    public let emptyMessage: String?
    public let emptyActionTitle: String?
    public let emptyActionSymbol: String?
    public let isEmptyActionEnabled: Bool
    public let emptyActionDisabledReason: String?
}

/// Complete immutable, `Sendable` presentation model for the lower half of the `Trade` page (`PLAN.md` §2 T16).
public struct TradeDetailViewModel: Sendable, Hashable, Codable {
    public let symbol: String
    public let underlyingSymbol: String
    public let contract: Contract?
    public let title: String
    public let isVisible: Bool
    public let isSideBySideLayout: Bool
    public let activeTab: TradeDetailTabId
    public let tabs: [TradeDetailTabButtonViewModel]
    public let book: TradeOrderBookViewModel
    public let tape: TradeTapeViewModel
    public let news: TradeNewsViewModel
    public let facts: TradeFactsViewModel
    public let activity: TradeActivityViewModel

    /// Expands compact IB venue codes into human-readable exchange names (`detail.js` `VN`).
    public static func venueDisplayName(_ rawCode: String) -> String {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        switch code {
        case "NSDQ", "NASDAQ": return "NASDAQ"
        case "CBOE": return "Cboe"
        case "ARCA": return "ARCA"
        case "BATS": return "BATS"
        case "BYX": return "BYX"
        case "EDGX": return "EDGX"
        case "EDGA": return "EDGA"
        case "IEX": return "IEX"
        case "MEMX": return "MEMX"
        case "NYSE": return "NYSE"
        case "AMEX": return "AMEX"
        default: return rawCode.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Strips leading IB wire headline metadata prefixes such as `"{A:800015:L:en:K:n/a:C:0.89}!Semiconductors lead..."` (`GATEWAY-FACTS.md`, `PLAN.md` §2 T16).
    public static func stripIBHeadlineMetadata(_ rawHeadline: String) -> String {
        var text = rawHeadline.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasPrefix("{"),
              let closeBrace = text.firstIndex(of: "}") {
            let afterBrace = text.index(after: closeBrace)
            if afterBrace < text.endIndex, text[afterBrace] == "!" {
                let afterBang = text.index(after: afterBrace)
                text = String(text[afterBang...]).trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                text = String(text[afterBrace...]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text
    }
}

// MARK: - KeelStore Trade Detail View-Model Projection & Actions

extension KeelStore {
    /// Builds the `TradeDetailViewModel` for `contract` or `symbol` (`navigation.activeSymbol` by default).
    public func tradeDetailViewModel(
        symbol explicitSymbol: String? = nil,
        contract explicitContract: Contract? = nil,
        box: ChartBox = ChartBox(x: 0.0, y: 0.0, width: 900.0, height: 312.0)
    ) async -> TradeDetailViewModel {
        let resolvedContract: Contract?
        let baseSymbol: String
        if let explicitContract {
            resolvedContract = explicitContract
            baseSymbol = explicitContract.symbol
        } else if let explicitSymbol {
            if let heldOpt = effectivePositions.first(where: { $0.id == explicitSymbol && $0.contract.kind == .option }) {
                resolvedContract = heldOpt.contract
                baseSymbol = heldOpt.contract.symbol
            } else {
                let norm = (try? Contract.normalizeUSSymbol(explicitSymbol))
                    ?? explicitSymbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                resolvedContract = CanonicalMarket.contract(for: norm)
                baseSymbol = norm
            }
        } else {
            baseSymbol = navigation.activeSymbol
            resolvedContract = CanonicalMarket.contract(for: baseSymbol)
        }

        let currentTD = currentReferenceTradeDate()
        let fillGroups = (try? await orderLedger.fillGroups(
            range: .sevenDays,
            currentTradeDate: currentTD
        )) ?? []

        return buildTradeDetailViewModel(
            baseSymbol: baseSymbol,
            contract: resolvedContract,
            box: box,
            fillGroups: fillGroups,
            currentTradeDate: currentTD
        )
    }

    // MARK: - Detail Tab, Order-Book Click, & Time-and-Sales Hover-Pause Actions

    public func selectTradeDetailTab(_ tab: TradeDetailTabId) {
        tradeDetailState.activeTab = tab
        notifyT16StateChanged()
    }

    /// Clicks a bid or ask level in the `Book` ladder, setting the limit price in `OrderDraft` without ever transmitting an order (`detail.js` `lv.pick`).
    @discardableResult
    public func clickOrderBookLevel(
        side: TradeOrderBookRowViewModel.Side,
        price: Double,
        symbol explicitSymbol: String? = nil
    ) -> Bool {
        let sym = explicitSymbol.flatMap { try? Contract.normalizeUSSymbol($0) } ?? navigation.activeSymbol
        let gate = currentTradeGate(forSymbol: sym)
        guard gate.isAllowed else {
            raiseT16GateAlert(gate.reason)
            return false
        }
        guard price.isFinite, price > 0.0,
              let contract = CanonicalMarket.contract(for: sym) ?? (try? Contract.stock(sym)),
              contract.isTradable else {
            return false
        }
        registerT16Contract(contract)

        let orderSide: OrderSide = (side == .ask) ? .buy : .sell
        let snapped = OrderPriceGrid.snap(price, contract: contract)

        if let existing = activeOrderDraft, existing.contract.symbol == sym, !existing.isOption, !existing.isCombo {
            let quote = quote(for: contract)
            var switched = existing.switchingMenuType(to: .limit, quote: quote).draft
            switched.limitPrice = snapped
            switched.rememberedLimitPrice = snapped
            switched.isTouched = true
            replaceT16ActiveOrderDraft(switched)
        } else {
            if activeOrderDraft != nil {
                closeOrderWindowParkingDraft()
            }
            let draft = OrderDraft(
                contract: contract,
                side: orderSide,
                orderType: "LMT",
                sizeMode: settings.defaultQuantityMode,
                quantity: 100,
                riskDollars: settings.defaultRiskPerTradeUSD,
                limitPrice: snapped,
                tif: settings.defaultTimeInForce,
                tradingHours: settings.defaultTradingHours,
                isTouched: true,
                rememberedLimitPrice: snapped
            )
            activateT16OrderDraft(draft, removeParkedKey: contract.id)
        }

        tradeDetailState.flashedBookLevelKey = "\(side.rawValue)\(snapped)"
        notifyT16StateChanged()
        return true
    }

    public func clearFlashedOrderBookLevel() {
        guard tradeDetailState.flashedBookLevelKey != nil else { return }
        tradeDetailState.flashedBookLevelKey = nil
        notifyT16StateChanged()
    }

    /// Freezes or unfreezes the Time & Sales tape while the pointer hovers over it, queuing arriving prints until pointer leave (`detail.js` `tape.enter`/`leave`, `PLAN.md` §2 T16).
    public func setTapePointerHovered(_ hovered: Bool, symbol explicitSymbol: String? = nil) {
        let sym = explicitSymbol.flatMap { try? Contract.normalizeUSSymbol($0) } ?? navigation.activeSymbol
        if hovered {
            if !tradeDetailState.isTapeHovered || tradeDetailState.pausedTapeSymbol != sym {
                let cid = equityAndIndexContractIdsBySymbol[sym] ?? CanonicalMarket.contract(for: sym)?.id ?? sym
                let livePrints = livePrintsByContractId[cid] ?? []
                let currentPrints = !livePrints.isEmpty
                    ? livePrints
                    : ChainAndBookGenerator.timeAndSales(symbol: sym, tick: currentSimulationTick, count: 30)
                let currentQuote = equityOrIndexQuote(forSymbol: sym)
                    ?? BarGenerator.quote(symbol: sym, tick: currentSimulationTick)
                tradeDetailState.isTapeHovered = true
                tradeDetailState.pausedTapeSymbol = sym
                tradeDetailState.pausedTapeTick = currentSimulationTick
                tradeDetailState.pausedTapePrints = currentPrints
                tradeDetailState.pausedTapeQuote = currentQuote
                tradeDetailState.pausedLivePrintBaselineCount = livePrints.count
            }
        } else {
            tradeDetailState.isTapeHovered = false
            tradeDetailState.pausedTapeSymbol = nil
            tradeDetailState.pausedTapeTick = nil
            tradeDetailState.pausedTapePrints = nil
            tradeDetailState.pausedTapeQuote = nil
            tradeDetailState.pausedLivePrintBaselineCount = 0
        }
        notifyT16StateChanged()
    }

    // MARK: - News Provider Filter, Article Reader, & Activity Actions

    public func setTradeNewsProviderFilter(_ providerCode: String?) {
        let cleaned = providerCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        tradeDetailState.selectedNewsProviderCode = (cleaned?.isEmpty == false) ? cleaned : nil
        notifyT16StateChanged()
    }

    /// Opens a news headline into the full article reader and marks it read (`detail.js` `dtOpen`).
    @discardableResult
    public func openNewsArticle(id articleId: String) async -> Bool {
        let trimmed = articleId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let matchedHeadline = mergedHeadlines(forSymbol: navigation.activeSymbol).first(where: {
            $0.id == trimmed || $0.articleId == trimmed
        })
        let resolvedArticleId = matchedHeadline?.articleId ?? trimmed
        let providerCode = matchedHeadline?.providerCode ?? ""

        let loaded: NewsArticleBody?
        if let fromBroker = try? await broker.newsArticle(providerCode: providerCode, articleId: resolvedArticleId) {
            loaded = fromBroker
        } else {
            loaded = NewsAndScannerDataset.article(id: resolvedArticleId)
        }
        guard let loaded else { return false }

        tradeDetailState.activeTab = .news
        tradeDetailState.openArticleId = loaded.id
        tradeDetailState.loadedArticle = loaded
        tradeDetailState.selectedHeadlineId = matchedHeadline?.id ?? loaded.id
        tradeDetailState.readArticleIds.insert(matchedHeadline?.id ?? loaded.id)
        tradeDetailState.readArticleIds.insert(loaded.id)
        notifyT16StateChanged()
        return true
    }

    public func closeNewsArticle() {
        guard tradeDetailState.openArticleId != nil || tradeDetailState.loadedArticle != nil else { return }
        tradeDetailState.openArticleId = nil
        tradeDetailState.loadedArticle = nil
        notifyT16StateChanged()
    }

    public func setNewsArticleRead(id: String, isRead: Bool) {
        if isRead {
            tradeDetailState.readArticleIds.insert(id)
        } else {
            tradeDetailState.readArticleIds.remove(id)
        }
        notifyT16StateChanged()
    }

    public func markOpenNewsArticleUnreadAndClose() {
        if let openId = tradeDetailState.openArticleId {
            tradeDetailState.readArticleIds.remove(openId)
        }
        if let selId = tradeDetailState.selectedHeadlineId {
            tradeDetailState.readArticleIds.remove(selId)
        }
        tradeDetailState.openArticleId = nil
        tradeDetailState.loadedArticle = nil
        notifyT16StateChanged()
    }

    @discardableResult
    public func replayNewsArticleMoment(id articleId: String) -> Bool {
        if let open = tradeDetailState.loadedArticle, open.id == articleId || open.articleId == articleId {
            let td = BarGenerator.tradeDateOffset(dayOffset: open.dayOffset, minuteET: open.minuteET)
            let relMin = (open.dayOffset < td) ? (open.minuteET - 1_440) : open.minuteET
            return enterReplay(dayOffset: td, relativeMinuteET: relMin)
        }
        if let h = mergedHeadlines(forSymbol: navigation.activeSymbol).first(where: { $0.id == articleId || $0.articleId == articleId }) {
            let td = BarGenerator.tradeDateOffset(dayOffset: h.dayOffset, minuteET: h.minuteET)
            let relMin = (h.dayOffset < td) ? (h.minuteET - 1_440) : h.minuteET
            return enterReplay(dayOffset: td, relativeMinuteET: relMin)
        }
        return false
    }

    /// Evaluates `Escape` inside the `Trade` details pane (`detail.js` `esc`: closes an open news article first).
    @discardableResult
    public func handleTradeDetailEscape() -> Bool {
        if tradeDetailState.openArticleId != nil || tradeDetailState.loadedArticle != nil {
            closeNewsArticle()
            return true
        }
        return false
    }

    @discardableResult
    public func replayActivityMoment(dayOffset: Int, minuteET: Int) -> Bool {
        let td = BarGenerator.tradeDateOffset(dayOffset: dayOffset, minuteET: minuteET)
        let relMin = (dayOffset < td) ? (minuteET - 1_440) : minuteET
        return enterReplay(dayOffset: td, relativeMinuteET: relMin)
    }

    // MARK: - Internal Builders (`Book`, `Tape`, `News`, `Facts`, `Activity`)

    private static let emptyBookTab = TradeOrderBookViewModel(
        isSideBySideWideLayout: true,
        isFullDepthSubscribed: false,
        isDelayed: false,
        isUnavailable: true,
        unavailableMessage: nil,
        bannerNotes: [],
        asksTop: [],
        bids: [],
        spreadText: nil,
        footerLines: []
    )

    private static let emptyTapeTab = TradeTapeViewModel(
        isPausedOnHover: false,
        caption: "",
        queuedPrintsCount: 0,
        isHalted: false,
        isDelayed: false,
        isUnavailable: true,
        unavailableMessage: nil,
        bannerNotes: [],
        rows: []
    )

    private static let emptyNewsTab = TradeNewsViewModel(
        caption: "",
        providerFilters: [],
        selectedProviderCode: nil,
        headlines: [],
        openArticle: nil,
        bulletins: [],
        emptyMessage: nil
    )

    private static let emptyFactsTab = TradeFactsViewModel(
        sections: [],
        tradingHoursCoverageBar: SessionSchedule.usEquities.coverage(
            for: .regular,
            tradeDate: .canonicalMockToday,
            now: TestClock.canonicalNow
        ),
        bannerNotes: []
    )

    private static let emptyActivityTab = TradeActivityViewModel(
        dayGroups: [],
        emptyMessage: nil,
        emptyActionTitle: nil,
        emptyActionSymbol: nil,
        isEmptyActionEnabled: false,
        emptyActionDisabledReason: nil
    )

    private func buildTradeDetailViewModel(
        baseSymbol: String,
        contract: Contract?,
        box: ChartBox,
        fillGroups: [TradeDayFillGroup],
        currentTradeDate: TradeDate,
        onlyActiveTab: Bool = false
    ) -> TradeDetailViewModel {
        viewModelBuildCount &+= 1
        let isOption = (contract?.kind == .option)
        let instSpec = CanonicalMarket.instrument(for: baseSymbol)
        let isIndex = (instSpec?.kind == .index) || (contract?.kind == .index)
        let dp = (contract?.minTick ?? 0.01) < 0.009 ? 4 : 2
        let quote = equityOrIndexQuote(forSymbol: baseSymbol)
            ?? BarGenerator.quote(symbol: baseSymbol, tick: currentSimulationTick)

        let isFrozen = !connectionState.isConnected && !replayEngine.isReplaying
        let frozenText = isFrozen ? phraseBook.frozenSince(currentLostConnectionClockLabel() ?? "now") : nil
        let bannerNotes: [String]
        if let frozenText {
            bannerNotes = [frozenText]
        } else if replayEngine.isReplaying {
            bannerNotes = [localizer.string("detail.bookNotRecordedReplay")]
        } else {
            bannerNotes = []
        }

        let wideSplit = box.width >= 600.0
        let contentHeight = max(120.0, box.height - 40.0)
        let bookWidth = wideSplit ? min(420.0, (box.width * 0.52).rounded()) : box.width
        let bookHeight = wideSplit ? contentHeight : (contentHeight * 0.6).rounded()
        let tapeHeight = wideSplit ? contentHeight : max(60.0, contentHeight - bookHeight - 1.0)

        let tabs: [TradeDetailTabButtonViewModel] = TradeDetailTabId.allCases.map { tab in
            TradeDetailTabButtonViewModel(
                id: tab,
                title: tab.localizedTitle(using: localizer),
                isSelected: tradeDetailState.activeTab == tab
            )
        }

        let activeTab = tradeDetailState.activeTab

        let bookVM: TradeOrderBookViewModel
        let tapeVM: TradeTapeViewModel
        if !onlyActiveTab || activeTab == .book {
            bookVM = buildOrderBook(
                baseSymbol: baseSymbol,
                contract: contract,
                isOption: isOption,
                isIndex: isIndex,
                quote: quote,
                decimals: dp,
                bookWidth: bookWidth,
                bookHeight: bookHeight,
                bannerNotes: bannerNotes
            )
            tapeVM = buildTape(
                baseSymbol: baseSymbol,
                contract: contract,
                isOption: isOption,
                isIndex: isIndex,
                quote: quote,
                decimals: dp,
                tapeHeight: tapeHeight,
                bannerNotes: bannerNotes
            )
        } else {
            bookVM = Self.emptyBookTab
            tapeVM = Self.emptyTapeTab
        }

        let newsVM: TradeNewsViewModel
        if !onlyActiveTab || activeTab == .news {
            newsVM = buildNews(baseSymbol: baseSymbol)
        } else {
            newsVM = Self.emptyNewsTab
        }

        let factsVM: TradeFactsViewModel
        if !onlyActiveTab || activeTab == .facts {
            factsVM = buildFacts(
                baseSymbol: baseSymbol,
                contract: contract,
                instrument: instSpec,
                quote: quote,
                decimals: dp,
                isFrozen: isFrozen,
                frozenNote: frozenText
            )
        } else {
            factsVM = Self.emptyFactsTab
        }

        let activityVM: TradeActivityViewModel
        if !onlyActiveTab || activeTab == .activity {
            activityVM = buildActivity(
                baseSymbol: baseSymbol,
                contract: contract,
                instrument: instSpec,
                fillGroups: fillGroups,
                currentTradeDate: currentTradeDate
            )
        } else {
            activityVM = Self.emptyActivityTab
        }

        let title: String
        if isOption, let contract {
            title = EngineText(localizer: localizer).contractLabel(contract)
        } else if let name = instSpec?.name {
            title = "\(baseSymbol) \u{00B7} \(name)"
        } else {
            title = baseSymbol
        }

        return TradeDetailViewModel(
            symbol: contract.map { EngineText(localizer: localizer).contractLabel($0) } ?? baseSymbol,
            underlyingSymbol: baseSymbol,
            contract: contract,
            title: title,
            isVisible: settings.showTradeDetails,
            isSideBySideLayout: wideSplit,
            activeTab: tradeDetailState.activeTab,
            tabs: tabs,
            book: bookVM,
            tape: tapeVM,
            news: newsVM,
            facts: factsVM,
            activity: activityVM
        )
    }

    private func buildOrderBook(
        baseSymbol: String,
        contract: Contract?,
        isOption: Bool,
        isIndex: Bool,
        quote: Quote?,
        decimals dp: Int,
        bookWidth: Double,
        bookHeight: Double,
        bannerNotes: [String]
    ) -> TradeOrderBookViewModel {
        let wideLadder = bookWidth >= 380.0
        let isDelayed = (quote?.feedKind.isDelayed == true)

        if isOption {
            return TradeOrderBookViewModel(
                isSideBySideWideLayout: wideLadder,
                isFullDepthSubscribed: false,
                isDelayed: isDelayed,
                isUnavailable: true,
                unavailableMessage: localizer.string("detail.noOptionBook"),
                bannerNotes: bannerNotes,
                asksTop: [],
                bids: [],
                spreadText: nil,
                footerLines: []
            )
        }

        let cid = contract?.id ?? equityAndIndexContractIdsBySymbol[baseSymbol] ?? baseSymbol
        let rawBook = liveDepthByContractId[cid]
            ?? ChainAndBookGenerator.orderBook(symbol: baseSymbol, tick: currentSimulationTick, levels: 10)

        if rawBook.bids.isEmpty && rawBook.asks.isEmpty {
            return TradeOrderBookViewModel(
                isSideBySideWideLayout: wideLadder,
                isFullDepthSubscribed: false,
                isDelayed: isDelayed,
                isUnavailable: true,
                unavailableMessage: rawBook.note.map(explained) ?? localizer.string(isIndex ? "tradeDetail.noIndexBook" : "tradeDetail.noBook"),
                bannerNotes: bannerNotes,
                asksTop: [],
                bids: [],
                spreadText: nil,
                footerLines: []
            )
        }

        let extraNotesHeight = Double(bannerNotes.count) * 18.0
        let avail = bookHeight - 30.0 - 22.0 - 26.0 - Double(wideLadder ? 3 : 5) * 18.0 - extraNotesHeight
        let maxVisibleLevels = max(
            1,
            min(10, wideLadder ? Int(floor(avail / 22.0)) : Int(floor((avail - 4.0) / 44.0)))
        )
        let clippedBook = OrderBookSnapshot(
            symbol: rawBook.symbol,
            bids: Array(rawBook.bids.prefix(maxVisibleLevels)),
            asks: Array(rawBook.asks.prefix(maxVisibleLevels)),
            isFullDepthSubscribed: rawBook.isFullDepthSubscribed,
            limitation: rawBook.limitation,
            note: rawBook.note
        )
        let depthGeom = ChartGeometry.depth(book: clippedBook, scaleBy: .cumulative)
        let gate = currentTradeGate(forSymbol: baseSymbol)

        func mapRow(_ row: DepthLadderRow, side: TradeOrderBookRowViewModel.Side, index: Int) -> TradeOrderBookRowViewModel {
            let flashKey = "\(side.rawValue)\(row.price)"
            let pxText = KeelFormat.decimal(row.price, decimals: dp)
            let barPct = max(2, Int((row.normalizedWidth * 100.0).rounded()))
            let vName = TradeDetailViewModel.venueDisplayName(row.marketMaker)
            let tip: String
            if gate.isAllowed {
                tip = localizer.format(side == .ask ? "tradeDetail.tip.buyAtPrice" : "tradeDetail.tip.sellAtPrice", pxText)
            } else {
                tip = gate.reason
            }
            return TradeOrderBookRowViewModel(
                id: "\(side.rawValue):\(index):\(pxText):\(row.marketMaker)",
                side: side,
                price: row.price,
                priceText: pxText,
                size: row.size,
                sizeText: KeelFormat.integer(row.size),
                cumulativeSize: row.cumulativeSize,
                barWidthPercent: barPct,
                venueCode: row.marketMaker,
                venueName: vName,
                isFlashing: tradeDetailState.flashedBookLevelKey == flashKey,
                isInteractive: gate.isAllowed,
                tooltip: tip
            )
        }

        let mappedAsks = depthGeom.asks.enumerated().map { mapRow($0.element, side: .ask, index: $0.offset) }
        let mappedBids = depthGeom.bids.enumerated().map { mapRow($0.element, side: .bid, index: $0.offset) }
        let asksTop = wideLadder ? mappedAsks : Array(mappedAsks.reversed())

        let spreadText: String?
        if let spread = depthGeom.spread, let mid = depthGeom.midpoint, mid > 0.0 {
            let spreadPct = (spread / mid) * 100.0
            spreadText = localizer.format(
                "tradeDetail.spreadLine",
                KeelFormat.decimal(spread, decimals: dp),
                KeelFormat.decimal(spreadPct, decimals: 3)
            )
        } else {
            spreadText = nil
        }

        let bestBidPx = depthGeom.bids.first?.price
        let bestAskPx = depthGeom.asks.first?.price
        var atBidVenues: [String] = []
        if let bestBidPx {
            for lvl in rawBook.bids where abs(lvl.price - bestBidPx) < 1e-9 {
                let v = TradeDetailViewModel.venueDisplayName(lvl.marketMaker)
                if !atBidVenues.contains(v) { atBidVenues.append(v) }
            }
        }
        var atAskVenues: [String] = []
        if let bestAskPx {
            for lvl in rawBook.asks where abs(lvl.price - bestAskPx) < 1e-9 {
                let v = TradeDetailViewModel.venueDisplayName(lvl.marketMaker)
                if !atAskVenues.contains(v) { atAskVenues.append(v) }
            }
        }
        let latestPrint = (livePrintsByContractId[cid]?.first)
            ?? ChainAndBookGenerator.timeAndSales(symbol: baseSymbol, tick: currentSimulationTick, count: 1).first
        let lastVenueClause = latestPrint.map {
            localizer.format("tradeDetail.venuesLastSuffix", TradeDetailViewModel.venueDisplayName($0.venue))
        } ?? ""
        let noneWord = localizer.string("tradeDetail.venueNone")
        let venuesLine = localizer.format(
            "tradeDetail.venuesAtBidAsk",
            atBidVenues.isEmpty ? noneWord : atBidVenues.joined(separator: ", "),
            atAskVenues.isEmpty ? noneWord : atAskVenues.joined(separator: ", ")
        ) + lastVenueClause

        var allBookVenues: [String] = []
        for lvl in (rawBook.bids + rawBook.asks) {
            let v = TradeDetailViewModel.venueDisplayName(lvl.marketMaker)
            if !allBookVenues.contains(v) { allBookVenues.append(v) }
        }
        let sourceLine = rawBook.isFullDepthSubscribed
            ? localizer.format("tradeDetail.smartBookFrom", allBookVenues.joined(separator: ", "))
            : (rawBook.note.map(explained) ?? localizer.string("tradeDetail.topOfBookOnly"))

        let usedDepth = max(1, dataBudget.depthLinesUsed)
        let limitDepth = max(1, dataBudget.depthLinesLimit)
        let budgetLine = localizer.format("tradeDetail.depthLinesShared", usedDepth, limitDepth)

        let footers: [TradeOrderBookFooterLineViewModel] = [
            TradeOrderBookFooterLineViewModel(
                id: "venues",
                text: venuesLine,
                tooltip: localizer.string("tradeDetail.tip.venues")
            ),
            TradeOrderBookFooterLineViewModel(
                id: "source",
                text: sourceLine,
                tooltip: rawBook.isFullDepthSubscribed
                    ? localizer.string("tradeDetail.tip.depthSmart")
                    : localizer.string("tradeDetail.tip.depthSubscription")
            ),
            TradeOrderBookFooterLineViewModel(
                id: "budget",
                text: budgetLine,
                tooltip: localizer.format("tradeDetail.tip.depthLimit", "\(limitDepth)")
            )
        ]

        return TradeOrderBookViewModel(
            isSideBySideWideLayout: wideLadder,
            isFullDepthSubscribed: rawBook.isFullDepthSubscribed,
            isDelayed: isDelayed,
            isUnavailable: false,
            unavailableMessage: nil,
            bannerNotes: bannerNotes,
            asksTop: asksTop,
            bids: mappedBids,
            spreadText: spreadText,
            footerLines: footers
        )
    }

    private func buildTape(
        baseSymbol: String,
        contract: Contract?,
        isOption: Bool,
        isIndex: Bool,
        quote: Quote?,
        decimals dp: Int,
        tapeHeight: Double,
        bannerNotes: [String]
    ) -> TradeTapeViewModel {
        let paused = tradeDetailState.isTapeHovered && tradeDetailState.pausedTapeSymbol == baseSymbol
        let caption = paused
            ? localizer.string("detail.tapePaused")
            : localizer.string("tradeDetail.fiveStreamsShared")
        let isDelayed = (quote?.feedKind.isDelayed == true)
        let isHalted = (quote?.isHalted == true)

        if isOption {
            return TradeTapeViewModel(
                isPausedOnHover: paused,
                caption: caption,
                queuedPrintsCount: 0,
                isHalted: isHalted,
                isDelayed: isDelayed,
                isUnavailable: true,
                unavailableMessage: localizer.string("detail.noOptionTape"),
                bannerNotes: bannerNotes,
                rows: []
            )
        }
        if isIndex {
            return TradeTapeViewModel(
                isPausedOnHover: paused,
                caption: caption,
                queuedPrintsCount: 0,
                isHalted: isHalted,
                isDelayed: isDelayed,
                isUnavailable: true,
                unavailableMessage: localizer.string("detail.noIndexTape"),
                bannerNotes: bannerNotes,
                rows: []
            )
        }

        let cid = contract?.id ?? equityAndIndexContractIdsBySymbol[baseSymbol] ?? baseSymbol
        let liveStreamPrints = livePrintsByContractId[cid] ?? []

        let sourcePrints: [TradePrint]
        let queuedCount: Int
        if paused, let frozenPrints = tradeDetailState.pausedTapePrints {
            sourcePrints = frozenPrints
            let liveArrived = max(0, liveStreamPrints.count - tradeDetailState.pausedLivePrintBaselineCount)
            let tickArrived = max(0, currentSimulationTick - (tradeDetailState.pausedTapeTick ?? currentSimulationTick))
            queuedCount = max(liveArrived, tickArrived)
        } else {
            sourcePrints = !liveStreamPrints.isEmpty
                ? liveStreamPrints
                : ChainAndBookGenerator.timeAndSales(symbol: baseSymbol, tick: currentSimulationTick, count: 30)
            queuedCount = 0
        }

        let avail = tapeHeight - 52.0 - Double(bannerNotes.count) * 18.0 - 20.0
        let visibleCount = max(1, min(30, Int(floor(avail / 22.0))))

        let rows: [TradeTapePrintRowViewModel] = Array(sourcePrints.prefix(visibleCount)).enumerated().map { idx, p in
            let glyph: String
            let word: String
            let tone: SemanticValueTone
            // The side was judged against the quote of the print's own moment; the quote of now says nothing about it.
            switch p.side {
            case .buy:
                glyph = "\u{25B2}"
                word = localizer.string("tradeDetail.atAskCap")
                tone = .positive
            case .sell:
                glyph = "\u{25BC}"
                word = localizer.string("tradeDetail.atBidCap")
                tone = .negative
            case .mid:
                glyph = "\u{2022}"
                word = localizer.string("tradeDetail.betweenBidAsk")
                tone = .neutral
            }

            let wall = EasternWallTime(date: p.timestamp)
            let hm = wall.timeLabel
            let secPadded = String(format: "%02d", wall.second)
            let timeWithSeconds: String
            if let spaceIdx = hm.firstIndex(of: " ") {
                timeWithSeconds = "\(hm[..<spaceIdx]):\(secPadded)\(hm[spaceIdx...])"
            } else {
                timeWithSeconds = "\(hm):\(secPadded)"
            }
            let pxFormatted = KeelFormat.decimal(p.price, decimals: dp)
            let sessionSuffix = (p.session != nil && p.session != SessionKind.regular.rawValue)
                ? " \u{00B7} \(p.session ?? "")"
                : ""

            return TradeTapePrintRowViewModel(
                id: "print:\(idx):\(p.timestamp.timeIntervalSince1970)",
                timeText: timeWithSeconds,
                price: p.price,
                priceWithGlyphText: "\(glyph) \(pxFormatted)",
                sideGlyph: glyph,
                sideWord: word,
                tone: tone,
                colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
                size: p.size,
                sizeText: KeelFormat.integer(p.size),
                venueName: TradeDetailViewModel.venueDisplayName(p.venue),
                tooltip: "\(word)\(sessionSuffix)"
            )
        }

        var notes = bannerNotes
        let refTimestamp = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let sched = contract.map { BarGenerator.sessionSchedule(for: $0) } ?? .usEquities
        if sched.session(at: refTimestamp) == .closed, let latest = sourcePrints.first {
            let wall = EasternWallTime(date: latest.timestamp)
            notes.append(localizer.format("trade.lastTradeAtET", wall.timeLabel))
        }

        return TradeTapeViewModel(
            isPausedOnHover: paused,
            caption: caption,
            queuedPrintsCount: queuedCount,
            isHalted: isHalted,
            isDelayed: isDelayed,
            isUnavailable: false,
            unavailableMessage: nil,
            bannerNotes: notes,
            rows: rows
        )
    }

    private func mergedHeadlines(forSymbol baseSymbol: String) -> [NewsHeadline] {
        var seen = Set<String>()
        var combined: [NewsHeadline] = []
        let matchingLive = liveHeadlines.filter {
            $0.relatedSymbols.contains(baseSymbol) || $0.relatedSymbols.isEmpty
        }
        for item in matchingLive where seen.insert(item.id).inserted {
            combined.append(item)
        }
        for item in NewsAndScannerDataset.headlines(symbol: baseSymbol, limit: 12) where seen.insert(item.id).inserted {
            combined.append(item)
        }
        combined.sort { lhs, rhs in
            if lhs.dayOffset != rhs.dayOffset {
                return lhs.dayOffset > rhs.dayOffset
            }
            return lhs.minuteET > rhs.minuteET
        }
        return Array(combined.prefix(16))
    }

    private func buildNews(baseSymbol: String) -> TradeNewsViewModel {
        let dayNames = WorkspaceDayNames(language: localizer.language)
        let selectedProvider = tradeDetailState.selectedNewsProviderCode
        var filters: [TradeNewsProviderFilterViewModel] = [
            TradeNewsProviderFilterViewModel(
                id: "ALL",
                providerCode: nil,
                title: localizer.string("portfolio.filter.all"),
                isSelected: selectedProvider == nil
            )
        ]
        for prov in NewsAndScannerDataset.providers {
            filters.append(
                TradeNewsProviderFilterViewModel(
                    id: prov.code,
                    providerCode: prov.code,
                    title: prov.name,
                    isSelected: selectedProvider == prov.code
                )
            )
        }

        let allForSymbol = mergedHeadlines(forSymbol: baseSymbol)
        let filtered = allForSymbol.filter { item in
            guard let selectedProvider else { return true }
            return item.providerCode == selectedProvider
        }

        // Headlines about the symbol first, then the market's, each newest first (`keel-data.js` `news`).
        let isAbout = { (n: NewsHeadline) in n.directlyMentionsQuerySymbol || n.relatedSymbols.contains(baseSymbol) }
        let ordered = filtered.filter(isAbout) + filtered.filter { !isAbout($0) }

        let headlineRows: [TradeNewsHeadlineRowViewModel] = ordered.map { n in
            let cleanTitle = TradeDetailViewModel.stripIBHeadlineMetadata(n.headline)
            let dayPrefix = (n.dayOffset == 0)
                ? ""
                : "\(dayNames.translated(CanonicalMarket.dayInfo(tradeDayOffset: n.dayOffset).shortLabel)), "
            let meta = "\(dayPrefix)\(explained("\(n.timeLabel) ET")) \u{00B7} \(n.providerName)"
            let isRead = tradeDetailState.readArticleIds.contains(n.id)
                || tradeDetailState.readArticleIds.contains(n.articleId)
            return TradeNewsHeadlineRowViewModel(
                id: n.id,
                articleId: n.articleId,
                providerCode: n.providerCode,
                providerName: n.providerName,
                cleanHeadline: cleanTitle,
                metadataLine: meta,
                dayOffset: n.dayOffset,
                minuteET: n.minuteET,
                isRead: isRead,
                isSelected: tradeDetailState.selectedHeadlineId == n.id,
                directlyMentionsSymbol: isAbout(n)
            )
        }

        let readerVM: TradeNewsArticleReaderViewModel?
        if let openId = tradeDetailState.openArticleId,
           let body = (tradeDetailState.loadedArticle?.id == openId ? tradeDetailState.loadedArticle : nil)
               ?? NewsAndScannerDataset.article(id: openId) {
            let cleanHead = TradeDetailViewModel.stripIBHeadlineMetadata(body.headline)
            let dayPrefix = (body.dayOffset == 0)
                ? ""
                : "\(dayNames.translated(CanonicalMarket.dayInfo(tradeDayOffset: body.dayOffset).shortLabel)), "
            let meta = "\(body.providerName) \u{00B7} \(dayPrefix)\(explained("\(body.timeLabel) ET"))"
            readerVM = TradeNewsArticleReaderViewModel(
                id: body.id,
                providerCode: body.providerCode,
                providerName: body.providerName,
                cleanHeadline: cleanHead,
                metadataLine: meta,
                relatedSymbolsLine: body.relatedSymbols.joined(separator: " \u{00B7} "),
                paragraphs: body.paragraphs.map(TradeDetailViewModel.stripIBHeadlineMetadata),
                dayOffset: body.dayOffset,
                minuteET: body.minuteET
            )
        } else {
            readerVM = nil
        }

        let rawBulletins = liveBulletins.isEmpty ? NewsAndScannerDataset.bulletins : liveBulletins
        let bulletinVMs: [TradeBulletinViewModel] = rawBulletins.map { b in
            let dayPrefix = (b.dayOffset == 0)
                ? localizer.string("portfolio.range.today")
                : dayNames.translated(CanonicalMarket.dayInfo(tradeDayOffset: b.dayOffset).shortLabel)
            return TradeBulletinViewModel(
                id: b.id,
                kind: b.kind,
                title: TradeDetailViewModel.stripIBHeadlineMetadata(b.title),
                body: TradeDetailViewModel.stripIBHeadlineMetadata(b.text),
                timestampLabel: "\(dayPrefix), \(KeelFormat.timeOfDay(minute: b.minuteET)) ET"
            )
        }

        let emptyMsg: String? = headlineRows.isEmpty
            ? localizer.format("tradeDetail.newsEmpty", baseSymbol)
            : nil

        return TradeNewsViewModel(
            caption: localizer.string("tradeDetail.newsCaption"),
            providerFilters: filters,
            selectedProviderCode: selectedProvider,
            headlines: headlineRows,
            openArticle: readerVM,
            bulletins: bulletinVMs,
            emptyMessage: emptyMsg
        )
    }

    private func buildFacts(
        baseSymbol: String,
        contract: Contract?,
        instrument: CanonicalInstrument?,
        quote: Quote?,
        decimals dp: Int,
        isFrozen: Bool,
        frozenNote: String?
    ) -> TradeFactsViewModel {
        var sections: [TradeFactSectionViewModel] = []
        let isOption = (contract?.kind == .option)
        let isIndex = (instrument?.kind == .index) || (contract?.kind == .index)
        let isETF = (instrument?.kind == .etf) || (contract?.kind == .etf)
        let lastPx = quote?.last ?? instrument?.last ?? 0.0

        func makeRow(
            id: String,
            label: String,
            value: String,
            tooltip: String = "",
            isWarning: Bool = false,
            isNow: Bool = false,
            badgeTag: String? = nil,
            isRange: Bool = false,
            lo: String? = nil,
            hi: String? = nil,
            markPct: Double? = nil,
            link: String? = nil
        ) -> TradeFactRowViewModel {
            TradeFactRowViewModel(
                id: id,
                label: label,
                value: value,
                tooltip: tooltip,
                isWarning: isWarning,
                isCurrentSessionNow: isNow,
                badgeTag: badgeTag,
                is52WeekRangeBar: isRange,
                rangeLowLabel: lo,
                rangeHighLabel: hi,
                rangeMarkPercent: markPct,
                linkedSymbol: link
            )
        }

        let dayNames = WorkspaceDayNames(language: localizer.language)
        let refNow = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let phrases = TradingPhrases(localizer: localizer, now: refNow)

        // 1. Account trading eligibility (`SOXL` complex products permission, `detail.js` `CANNOT`)
        if !isOption, let reasons = instrument?.ineligibilityReasons, !reasons.isEmpty {
            let joined = reasons.joined(separator: " ")
            sections.append(
                TradeFactSectionViewModel(
                    id: "account",
                    title: localizer.string("tradeDetail.factSection.account"),
                    rows: [
                        makeRow(
                            id: "account:ineligible",
                            label: localizer.string("tradeDetail.fact.trading"),
                            value: localizer.format("tradeDetail.fact.ineligible", "\(joined)"),
                            tooltip: localizer.string("tradeDetail.tip.ineligible"),
                            isWarning: true
                        )
                    ]
                )
            )
        }

        // 2. Option contract facts OR stock/ETF/index Price, Volume, Volatility, Events, Short selling
        if isOption, let contract, let opt = contract.option {
            let optQuote = self.quote(for: contract)
            let expiryTD = TradeDate(yyyymmdd: opt.expiry) ?? currentReferenceTradeDate()
            let dte = max(0, expiryTD.calendarDays(from: currentReferenceTradeDate()))
            let markVal = optQuote?.markPrice ?? optQuote?.midpoint
            let delta = optQuote?.greeks?.delta
            let theta = optQuote?.greeks?.theta
            let greeksText: String
            if let delta, let theta {
                greeksText = "\(KeelFormat.signed(delta, decimals: 2)) \u{00B7} \(KeelFormat.signed(theta, decimals: 2))"
            } else {
                greeksText = KeelFormat.emDash
            }
            sections.append(
                TradeFactSectionViewModel(
                    id: "contract",
                    title: localizer.string("tradeDetail.factSection.contract"),
                    rows: [
                        makeRow(
                            id: "opt:name",
                            label: localizer.string("watchlist.kind.option"),
                            value: localizer.language == .english ? contract.displayLabel : phrases.contractLabel(contract),
                            tooltip: localizer.string("tradeDetail.tip.contractDetails")
                        ),
                        makeRow(
                            id: "opt:und",
                            label: localizer.string("tradeDetail.fact.underlying"),
                            value: "\(baseSymbol) \(KeelFormat.decimal(lastPx, decimals: 2))",
                            link: baseSymbol
                        ),
                        makeRow(id: "opt:mult", label: localizer.string("tradeDetail.fact.multiplier"), value: localizer.format("tradeDetail.fact.sharesPerContract", "\(opt.multiplier)")),
                        makeRow(id: "opt:dte", label: localizer.string("portfolio.col.daysToExpiry"), value: String(dte)),
                        makeRow(id: "opt:mark", label: localizer.string("tradeDetail.fact.mark"), value: KeelFormat.decimal(markVal, decimals: 2), tooltip: localizer.string("tradeDetail.tip.mark")),
                        makeRow(id: "opt:greeks", label: "\(localizer.string("portfolio.col.delta")) \u{00B7} \(localizer.string("portfolio.col.theta").lowercased())", value: greeksText, tooltip: localizer.string("tradeDetail.tip.greeks")),
                        makeRow(id: "opt:step", label: localizer.string("tradeDetail.fact.priceStep"), value: localizer.format("tradeDetail.fact.fromIBKR", KeelFormat.decimal(contract.minTick, decimals: 2)))
                    ]
                )
            )
        } else if let instrument {
            let w52 = BarGenerator.week52Range(symbol: baseSymbol)
            let lo = quote?.week52Low ?? w52?.low ?? instrument.previousClose
            let hi = quote?.week52High ?? w52?.high ?? instrument.last
            let pctPos = ChartGeometry.rangePosition(low: lo, high: hi, value: lastPx) * 100.0
            let roundedPos = (pctPos * 100.0).rounded() / 100.0
            var priceRows: [TradeFactRowViewModel] = [
                makeRow(
                    id: "price:52w",
                    label: localizer.string("tradeDetail.fact.52wkRange"),
                    value: "\(KeelFormat.decimal(lo, decimals: dp)) \u{2013} \(KeelFormat.decimal(hi, decimals: dp))",
                    tooltip: localizer.string("tradeDetail.tip.52wkRange"),
                    isRange: true,
                    lo: KeelFormat.decimal(lo, decimals: dp),
                    hi: KeelFormat.decimal(hi, decimals: dp),
                    markPct: roundedPos
                )
            ]
            if isETF && !isIndex && lastPx > 0.0 {
                let nav = quote?.indicativeNAV ?? ((lastPx / 1.0004 * 100.0).rounded() / 100.0)
                let prem = nav > 0.0 ? ((lastPx / nav) - 1.0) * 100.0 : 0.0
                priceRows.append(
                    makeRow(
                        id: "price:nav",
                        label: localizer.string("tradeDetail.fact.indicativeNAV"),
                        value: localizer.format("tradeDetail.fact.navPremium", KeelFormat.decimal(nav, decimals: 2), KeelFormat.percent(prem, decimals: 2, signed: true)),
                        tooltip: localizer.string("tradeDetail.tip.nav")
                    )
                )
            }
            sections.append(TradeFactSectionViewModel(id: "price", title: localizer.string("tradeDetail.factSection.price"), rows: priceRows))

            if !isIndex, let vol = quote?.volume {
                let avgVol = quote?.averageVolume ?? instrument.averageVolume
                let pctClause: String
                if avgVol > 0 {
                    let pct = Int(((Double(vol) / Double(avgVol)) * 100.0).rounded())
                    pctClause = localizer.format("tradeDetail.fact.pctOfUsual", pct)
                } else {
                    pctClause = ""
                }
                sections.append(
                    TradeFactSectionViewModel(
                        id: "volume",
                        title: localizer.string("tradeDetail.factSection.volume"),
                        rows: [
                            makeRow(
                                id: "vol:today",
                                label: localizer.string("tradeDetail.fact.today"),
                                value: "\(KeelFormat.volume(vol))\(pctClause)",
                                tooltip: localizer.string("tradeDetail.tip.volume")
                            ),
                            makeRow(
                                id: "vol:avg",
                                label: localizer.string("tradeDetail.fact.avgVol90d"),
                                value: KeelFormat.volume(avgVol),
                                tooltip: localizer.string("tradeDetail.tip.fromIBKR")
                            )
                        ]
                    )
                )
            }

            if let volPt = BarGenerator.volatilityHistory(symbol: baseSymbol, days: 1).last {
                var volRows: [TradeFactRowViewModel] = []
                if !isIndex {
                    volRows.append(
                        makeRow(
                            id: "vlt:iv",
                            label: localizer.string("tradeDetail.fact.impliedIV"),
                            value: "\(KeelFormat.decimal(volPt.impliedVolatility * 100.0, decimals: 1))%",
                            tooltip: localizer.string("tradeDetail.tip.impliedIV")
                        )
                    )
                }
                volRows.append(
                    makeRow(
                        id: "vlt:hv",
                        label: localizer.string("tradeDetail.fact.historicalHV"),
                        value: "\(KeelFormat.decimal(volPt.historicalVolatility * 100.0, decimals: 1))%",
                        tooltip: localizer.string("tradeDetail.tip.historicalHV")
                    )
                )
                if !isIndex {
                    let spreadPts = (volPt.impliedVolatility - volPt.historicalVolatility) * 100.0
                    volRows.append(
                        makeRow(
                            id: "vlt:diff",
                            label: localizer.string("tradeDetail.fact.ivAgainstHV"),
                            value: localizer.format("tradeDetail.fact.pointsSpread", KeelFormat.signed(spreadPts, decimals: 1)),
                            tooltip: localizer.string(
                                volPt.impliedVolatility > volPt.historicalVolatility
                                    ? "tradeDetail.tip.pricesMoreMovement"
                                    : "tradeDetail.tip.pricesLessMovement"
                            )
                        )
                    )
                }
                sections.append(TradeFactSectionViewModel(id: "volatility", title: localizer.string("tradeDetail.factSection.volatility"), rows: volRows))
            }

            if !isIndex {
                var eventRows: [TradeFactRowViewModel] = []
                if let div = instrument.dividend {
                    eventRows.append(
                        makeRow(
                            id: "evt:div",
                            label: localizer.string("tradeDetail.fact.nextDividend"),
                            value: "\(dayNames.translated(div.nextExDate)) \u{00B7} \(KeelFormat.decimal(div.nextAmount, decimals: 2))",
                            tooltip: localizer.string("tradeDetail.tip.nextDividend")
                        )
                    )
                    if lastPx > 0.0 {
                        let yld = (div.nextTwelveMonths / lastPx) * 100.0
                        eventRows.append(
                            makeRow(
                                id: "evt:yield",
                                label: localizer.string("tradeDetail.fact.yield12m"),
                                value: "\(KeelFormat.decimal(yld, decimals: 2))%",
                                tooltip: localizer.string("tradeDetail.tip.yield")
                            )
                        )
                    }
                } else {
                    eventRows.append(
                        makeRow(id: "evt:divNone", label: localizer.string("tradeDetail.fact.dividend"), value: localizer.string("tradeDetail.fact.dividendNone"))
                    )
                }
                if !isETF, let earn = instrument.earnings {
                    eventRows.append(
                        makeRow(
                            id: "evt:earn",
                            label: localizer.string("tradeDetail.fact.nextEarnings"),
                            value: "\(dayNames.translated(earn.shortLabel)), \(earn.timing.localizedLabel(using: localizer)) (\(phraseBook.est))",
                            tooltip: localizer.string("tradeDetail.tip.earnings")
                        )
                    )
                }
                sections.append(TradeFactSectionViewModel(id: "events", title: localizer.string("tradeDetail.factSection.events"), rows: eventRows))

                let shLvl = quote?.shortableLevel ?? instrument.shortableLevel
                let shShares = quote?.shortableShares ?? instrument.shortableShares
                let shWord: String
                if let shLvl {
                    if shLvl > 2.5 {
                        shWord = localizer.string("tradeDetail.fact.shortable")
                    } else if shLvl > 1.5 {
                        shWord = localizer.string("tradeDetail.fact.hardToBorrow")
                    } else {
                        shWord = localizer.string("tradeDetail.fact.notShortable")
                    }
                } else {
                    shWord = localizer.string("tradeDetail.fact.unknown")
                }
                let fullShortValue = shWord + (shShares.map {
                    " \u{00B7} " + localizer.format("tradeDetail.fact.shares", KeelFormat.volume($0))
                } ?? "")
                var shortRows: [TradeFactRowViewModel] = [
                    makeRow(
                        id: "short:status",
                        label: localizer.string("tradeDetail.fact.shortable"),
                        value: fullShortValue,
                        tooltip: localizer.string("tradeDetail.tip.shortable")
                    )
                ]
                if let fee = quote?.borrowFeeRate ?? instrument.borrowFeeRate {
                    shortRows.append(
                        makeRow(
                            id: "short:fee",
                            label: localizer.string("tradeDetail.fact.borrowFee"),
                            value: localizer.format("tradeDetail.fact.feePerYear", KeelFormat.decimal(fee, decimals: 2)),
                            tooltip: localizer.string("tradeDetail.tip.borrowFee")
                        )
                    )
                }
                sections.append(TradeFactSectionViewModel(id: "short", title: localizer.string("tradeDetail.factSection.short"), rows: shortRows))
            }
        }

        // 3. Auction & Trading Hours (`SessionSchedule` + `CoverageBar`)
        let resolvedContract = contract ?? CanonicalMarket.contract(for: baseSymbol)
        let schedule = resolvedContract.map { BarGenerator.sessionSchedule(for: $0) } ?? .usEquities
        let refTimestamp = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let wallNow = EasternWallTime(date: refTimestamp)
        let owningTD = schedule.tradeDate(wallTime: wallNow)
        let tdOffset = owningTD.mockDayOffset
        let dayInfo = CanonicalMarket.dayInfo(tradeDayOffset: tdOffset)

        if !isIndex && !isOption,
           let regSeg = dayInfo.sessions.first(where: { $0.session == .regular }),
           wallNow.calendarDate.mockDayOffset == regSeg.startDayOffset {
            let m = wallNow.minuteOfDay
            let nearOpen = (m >= regSeg.startMinuteET - 10 && m < regSeg.startMinuteET)
            let nearClose = (m >= regSeg.endMinuteET - 10 && m < regSeg.endMinuteET)
            let auctionRow: TradeFactRowViewModel
            if nearOpen || nearClose {
                let avgVol = instrument?.averageVolume ?? 0
                let indVol = Int((Double(avgVol) * 0.012).rounded())
                let imbVol = Int((Double(indVol) * 0.15).rounded())
                auctionRow = makeRow(
                    id: "auction:ind",
                    label: localizer.string(nearClose ? "tradeDetail.fact.closingAuction" : "tradeDetail.fact.openingAuction"),
                    value: localizer.format("tradeDetail.fact.auctionValue", KeelFormat.volume(indVol), KeelFormat.decimal(lastPx, decimals: dp), KeelFormat.volume(imbVol)),
                    tooltip: localizer.string("tradeDetail.tip.auction")
                )
            } else {
                auctionRow = makeRow(
                    id: "auction:when",
                    label: localizer.string("tradeDetail.fact.indicativeFigures"),
                    value: localizer.format("tradeDetail.fact.auctionFrom", KeelFormat.timeOfDay(minute: regSeg.startMinuteET - 10), KeelFormat.timeOfDay(minute: regSeg.endMinuteET - 10)),
                    tooltip: localizer.string("tradeDetail.tip.auctionFrom")
                )
            }
            sections.append(TradeFactSectionViewModel(id: "auction", title: localizer.string("tradeDetail.factSection.auction"), rows: [auctionRow]))
        }

        let segs = schedule.segments(for: owningTD).filter { $0.kind != .closed }
        var hourRows: [TradeFactRowViewModel] = segs.enumerated().map { idx, seg in
            let isNow = (wallNow >= seg.start && wallNow < seg.end)
            return makeRow(
                id: "hrs:\(idx):\(seg.kind.rawValue)",
                label: phraseBook.sessionName(seg.kind),
                value: localizer.format("tradeDetail.fact.hoursSpanET", seg.start.timeLabel, seg.end.timeLabel),
                tooltip: localizer.string("tradeDetail.tip.contractDetails"),
                isNow: isNow,
                badgeTag: isNow ? localizer.string("tradeDetail.now") : nil
            )
        }
        if BarGenerator.isHalfDay(dayOffset: tdOffset) {
            hourRows.append(
                makeRow(
                    id: "hrs:half",
                    label: localizer.string("tradeDetail.fact.halfDay"),
                    value: localizer.string("tradeDetail.fact.halfDayEarly"),
                    tooltip: localizer.string("tradeDetail.tip.contractDetails"),
                    isWarning: true
                )
            )
        }
        let hoursTitle = (tdOffset == 0)
            ? localizer.string("tradeDetail.factSection.hoursToday")
            : localizer.format("tradeDetail.factSection.hoursDate", dayNames.translated(dayInfo.label))
        sections.append(TradeFactSectionViewModel(id: "hours", title: hoursTitle, rows: hourRows))

        // 4. Listing & Data Feed
        var listingRows: [TradeFactRowViewModel] = []
        if isIndex {
            let proxy = instrument?.proxyETFSymbol ?? "SPY"
            listingRows.append(
                makeRow(
                    id: "list:idx",
                    label: localizer.string("tradeDetail.fact.trading"),
                    value: localizer.format("tradeDetail.fact.indexReadOnly", "\(proxy)"),
                    link: proxy
                )
            )
        }
        if !isOption {
            let minTick = resolvedContract?.minTick ?? 0.01
            listingRows.append(
                makeRow(
                    id: "list:step",
                    label: localizer.string("tradeDetail.fact.priceStep"),
                    value: localizer.format("tradeDetail.fact.fromIBKR", KeelFormat.decimal(minTick, decimals: 2))
                )
            )
        }
        let primaryExch = instrument?.primaryExchange ?? resolvedContract?.primaryExchange ?? "NASDAQ"
        listingRows.append(
            makeRow(
                id: "list:exch",
                label: localizer.string("tradeDetail.fact.listingExchange"),
                value: isIndex ? primaryExch : localizer.format("tradeDetail.fact.routedSmart", primaryExch)
            )
        )
        let dataValue: String
        let dataTip: String
        if quote?.feedKind.isDelayed == true || instrument?.feedKind.isDelayed == true {
            dataValue = phraseBook.delayed15To20Min
            dataTip = localizer.string("tradeDetail.tip.delayed")
        } else if replayEngine.isReplaying {
            dataValue = localizer.string("tradeDetail.fact.dataHistory")
            dataTip = localizer.string("tradeDetail.tip.replayData")
        } else {
            dataValue = localizer.string("replay.live")
            dataTip = localizer.string("tradeDetail.tip.streaming")
        }
        listingRows.append(makeRow(id: "list:data", label: localizer.string("tradeDetail.fact.data"), value: dataValue, tooltip: dataTip))
        sections.append(TradeFactSectionViewModel(id: "listing", title: localizer.string("tradeDetail.factSection.listing"), rows: listingRows))

        let covChoice: TradingHoursChoice = (isIndex || (isOption && !schedule.hasExtendedSessions))
            ? .regular
            : .earlyDay
        let coverageBar = schedule.coverage(for: covChoice, tradeDate: owningTD, now: refTimestamp)

        return TradeFactsViewModel(
            sections: sections,
            tradingHoursCoverageBar: coverageBar,
            bannerNotes: isFrozen ? [frozenNote].compactMap { $0 } : []
        )
    }

    private func buildActivity(
        baseSymbol: String,
        contract: Contract?,
        instrument: CanonicalInstrument?,
        fillGroups: [TradeDayFillGroup],
        currentTradeDate: TradeDate
    ) -> TradeActivityViewModel {
        let isOption = (contract?.kind == .option)
        let optionId = isOption ? contract?.id : nil

        struct RawActivityEntry {
            let id: String
            let referenceId: String
            let kind: TradeActivityRowViewModel.Kind
            let tradeDayOffset: Int
            let dayOffset: Int
            let minuteET: Int?
            let kindWord: String
            let summaryText: String
            let sourceLabel: String
            let tooltip: String
            let selectionTarget: WorkspaceSelection
        }

        var entries: [RawActivityEntry] = []
        let todayOffset = currentTradeDate.mockDayOffset
        let dayNames = WorkspaceDayNames(language: localizer.language)
        let engineText = EngineText(localizer: localizer)
        let refNow = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let phrases = TradingPhrases(localizer: localizer, now: refNow)

        func matchesContract(_ candidate: Contract) -> Bool {
            if let optionId {
                return candidate.id == optionId
            }
            return candidate.symbol == baseSymbol
        }

        // 1. Working & rejected orders (`IB Gateway`)
        for ord in effectiveOpenOrders where matchesContract(ord.contract) {
            guard !portfolioState.clearedRejectedOrderIds.contains(ord.id) else { continue }
            let word = localizer.string((ord.status == .inactive) ? "portfolio.rejectedState" : "tradeDetail.activity.order")
            let described = OrderDescriber.describe(ord)
            let ordTitle = localizer.language == .english
                ? described.title
                : phrases.title(of: OrderTicketViewModel.draft(for: ord), quote: equityOrIndexQuote(forSymbol: ord.contract.symbol))
            let ordDetail = localizer.language == .english ? described.detail : phrases.contractName(ord.contract)
            let ordState = phrases.text(described.state)
            entries.append(
                RawActivityEntry(
                    id: "act:order:\(ord.id)",
                    referenceId: ord.id,
                    kind: .order,
                    tradeDayOffset: todayOffset,
                    dayOffset: todayOffset,
                    minuteET: replayEngine.isReplaying ? replayEngine.moment.calendarMinuteET : EasternWallTime(date: clock.now).minuteOfDay,
                    kindWord: word,
                    summaryText: "\(ordTitle) \u{00B7} \(ordDetail) \u{00B7} \(ordState)",
                    sourceLabel: phraseBook.ibGateway,
                    tooltip: localizer.string("tradeDetail.tip.workingOrder"),
                    selectionTarget: .order(id: ord.id)
                )
            )
        }

        // 2. Execution fills across trade dates (`IB Gateway` / `Recorded by Keel` / `IB statement`)
        for grp in fillGroups {
            let grpOffset = grp.tradeDate.mockDayOffset
            let srcLbl: String
            switch grp.source {
            case .ibGateway: srcLbl = phraseBook.ibGateway
            case .recordedByKeel: srcLbl = phraseBook.recorded
            case .ibStatement: srcLbl = phraseBook.statement
            }
            for fill in grp.rows where matchesContract(fill.execution.contract) {
                let exec = fill.execution
                let wall = EasternWallTime(date: exec.timestamp)
                let verb = localizer.string((exec.side == .buy) ? "portfolio.bought" : "portfolio.sold")
                let vName = TradeDetailViewModel.venueDisplayName(exec.venue)
                entries.append(
                    RawActivityEntry(
                        id: "act:fill:\(fill.id)",
                        referenceId: fill.id,
                        kind: .fill,
                        tradeDayOffset: grpOffset,
                        dayOffset: wall.calendarDate.mockDayOffset,
                        minuteET: wall.minuteOfDay,
                        kindWord: localizer.string("tradeDetail.activity.fill"),
                        summaryText: "\(verb) \(KeelFormat.integer(exec.quantity)) @ \(KeelFormat.decimal(exec.price, decimals: 2)) \u{00B7} \(vName)",
                        sourceLabel: srcLbl,
                        tooltip: grp.source.note,
                        selectionTarget: .fill(id: fill.id)
                    )
                )
            }
        }

        // 3. Today's cancelled/expired orders (`IB Gateway`, today-only per `T23`)
        for comp in effectiveCompletedOrders where matchesContract(comp.order.contract) {
            guard comp.outcome == .cancelled || comp.outcome == .expired else { continue }
            let wall = comp.completedAt.map { EasternWallTime(date: $0) }
            let dayOff = wall?.calendarDate.mockDayOffset ?? todayOffset
            let minOff = wall?.minuteOfDay ?? 570
            let tdOff = BarGenerator.tradeDateOffset(dayOffset: dayOff, minuteET: minOff)
            let ord = comp.order
            let px = ord.relevantStopPrice ?? ord.relevantLimitPrice
            let pxClause = px.map { " \(KeelFormat.decimal($0, decimals: 2))" } ?? ""
            let reason = !comp.statusText.isEmpty
                ? comp.statusText
                : localizer.string(comp.outcome == .expired ? "tradeDetail.activity.expired" : "tradeDetail.activity.cancelled")
            let sideWord = localizer.string(ord.side == .buy ? "trade.buy" : "trade.sell")
            entries.append(
                RawActivityEntry(
                    id: "act:cancel:\(ord.id)",
                    referenceId: ord.id,
                    kind: .cancelled,
                    tradeDayOffset: tdOff,
                    dayOffset: dayOff,
                    minuteET: minOff,
                    kindWord: localizer.string("tradeDetail.activity.cancelled"),
                    summaryText: "\(sideWord) \(KeelFormat.integer(ord.totalQuantity)) \(ord.orderType)\(pxClause) \u{00B7} \(explained(reason))",
                    sourceLabel: phraseBook.ibGateway,
                    tooltip: DataSourceTag.ibGateway.note,
                    selectionTarget: .cancelledOrder(id: ord.id)
                )
            )
        }

        // 4. Alerts on `symbol` (`Keel`)
        for rule in alertEngineState.rules where rule.subject.underlyingSymbol == baseSymbol {
            if isOption, rule.subject.contract?.id != optionId {
                continue
            }
            let summary = engineText.alertSentence(rule)
            let stateSuffix = rule.isEnabled ? "" : localizer.string("tradeDetail.activity.alertOffSuffix")
            // An alert stands on the trade date it was set on.
            let setAt = EasternWallTime(date: rule.createdAt)
            let setOn = BarGenerator.tradeDateOffset(
                dayOffset: setAt.calendarDate.mockDayOffset,
                minuteET: setAt.minuteOfDay
            )
            entries.append(
                RawActivityEntry(
                    id: "act:alert:\(rule.id)",
                    referenceId: rule.id,
                    kind: .alert,
                    tradeDayOffset: setOn,
                    dayOffset: setOn,
                    minuteET: nil,
                    kindWord: localizer.string("tradeDetail.activity.alert"),
                    summaryText: "\(summary)\(stateSuffix)",
                    sourceLabel: "Keel",
                    tooltip: phraseBook.watchesWhileOpen,
                    selectionTarget: .alert(id: rule.id)
                )
            )
        }

        // 5. Non-connection notifications on `symbol` (`Keel`)
        for entry in notificationEntries {
            let item = entry.item
            guard item.symbol == baseSymbol, item.kind != .connection else { continue }
            let wall = EasternWallTime(date: item.timestamp)
            let dayOff = wall.calendarDate.mockDayOffset
            let minOff = wall.minuteOfDay
            let tdOff = BarGenerator.tradeDateOffset(dayOffset: dayOff, minuteET: minOff)
            entries.append(
                RawActivityEntry(
                    id: "act:notif:\(item.id)",
                    referenceId: item.id,
                    kind: .notification,
                    tradeDayOffset: tdOff,
                    dayOffset: dayOff,
                    minuteET: minOff,
                    kindWord: localizer.string("tradeDetail.activity.notice"),
                    summaryText: engineText.title(of: item),
                    sourceLabel: "Keel",
                    tooltip: localizer.string("tradeDetail.tip.keelNotification"),
                    selectionTarget: .notification(id: item.id)
                )
            )
        }

        entries.sort { lhs, rhs in
            let lLinear = lhs.dayOffset * 1_440 + (lhs.minuteET ?? 0)
            let rLinear = rhs.dayOffset * 1_440 + (rhs.minuteET ?? 0)
            if lLinear != rLinear {
                return lLinear > rLinear
            }
            return lhs.id < rhs.id
        }

        var groups: [TradeActivityDayGroupViewModel] = []
        for entry in entries {
            let canReplay = (entry.minuteET != nil && entry.kind != .order && entry.kind != .alert)
            let timeStr = entry.minuteET.map { KeelFormat.timeOfDay(minute: $0) }
                ?? dayNames.translated(CanonicalMarket.dayInfo(tradeDayOffset: entry.dayOffset).shortLabel)
            let rowVM = TradeActivityRowViewModel(
                id: entry.id,
                referenceId: entry.referenceId,
                kind: entry.kind,
                timeLabel: timeStr,
                kindWord: entry.kindWord,
                summaryText: entry.summaryText,
                sourceLabel: entry.sourceLabel,
                tooltip: entry.tooltip,
                dayOffset: entry.dayOffset,
                minuteET: entry.minuteET,
                canReplayMoment: canReplay,
                selectionTarget: entry.selectionTarget,
                isSelected: selection == entry.selectionTarget
            )
            if let lastIdx = groups.indices.last, groups[lastIdx].tradeDayOffset == entry.tradeDayOffset {
                let old = groups[lastIdx]
                groups[lastIdx] = TradeActivityDayGroupViewModel(
                    id: old.id,
                    tradeDayOffset: old.tradeDayOffset,
                    title: old.title,
                    rows: old.rows + [rowVM]
                )
            } else {
                let di = dayNames.translated(CanonicalMarket.dayInfo(tradeDayOffset: entry.tradeDayOffset).label)
                let todaySuffix = entry.tradeDayOffset == 0
                    ? " \u{00B7} \(localizer.string("portfolio.range.today").lowercased())"
                    : ""
                let head = di + todaySuffix
                groups.append(
                    TradeActivityDayGroupViewModel(
                        id: "td:\(entry.tradeDayOffset)",
                        tradeDayOffset: entry.tradeDayOffset,
                        title: head,
                        rows: [rowVM]
                    )
                )
            }
        }

        let isTradable = (instrument?.kind != .index) && (contract?.isTradable ?? true)
        let gate = currentTradeGate(forSymbol: baseSymbol)
        let emptyMsg: String? = groups.isEmpty
            ? localizer.format("tradeDetail.activity.empty", "\(baseSymbol)")
            : nil
        let emptyActionTitle: String?
        let emptyActionSym: String?
        if groups.isEmpty {
            if isTradable {
                emptyActionTitle = localizer.string("command.newOrder")
                emptyActionSym = baseSymbol
            } else {
                let proxy = instrument?.proxyETFSymbol ?? "SPY"
                emptyActionTitle = localizer.format("trade.showProxy", proxy)
                emptyActionSym = proxy
            }
        } else {
            emptyActionTitle = nil
            emptyActionSym = nil
        }

        return TradeActivityViewModel(
            dayGroups: groups,
            emptyMessage: emptyMsg,
            emptyActionTitle: emptyActionTitle,
            emptyActionSymbol: emptyActionSym,
            isEmptyActionEnabled: isTradable ? gate.isAllowed : true,
            emptyActionDisabledReason: (isTradable && !gate.isAllowed) ? gate.reason : nil
        )
    }
}

// MARK: - A04: details pane without waiting for the ledger

extension KeelStore {
    /// The details pane for the symbol on show, built at once from what the store holds.
    ///
    /// `fillGroups` are the groups the page read from the ledger last (`tradeDetailFillGroups()`).
    public func tradeDetailViewModelImmediate(
        box: ChartBox,
        fillGroups: [TradeDayFillGroup]
    ) -> TradeDetailViewModel {
        let symbol = navigation.activeSymbol
        return buildTradeDetailViewModel(
            baseSymbol: symbol,
            contract: CanonicalMarket.contract(for: symbol),
            box: box,
            fillGroups: fillGroups,
            currentTradeDate: currentReferenceTradeDate(),
            onlyActiveTab: true
        )
    }

    /// The fills of the last seven trade dates, for the Activity tab.
    public func tradeDetailFillGroups() async -> [TradeDayFillGroup] {
        (try? await orderLedger.fillGroups(range: .sevenDays, currentTradeDate: currentReferenceTradeDate())) ?? []
    }

    /// An article open for reading is the store's transient tool, so Escape closes it first.
    public static let newsReaderToolId = "detail.reader"

    /// Marks a headline as the selected one without opening it (the arrow keys and the right-click menu).
    public func selectNewsHeadline(id: String?) {
        guard tradeDetailState.selectedHeadlineId != id else { return }
        tradeDetailState.selectedHeadlineId = id
        notifyT16StateChanged()
    }
}
