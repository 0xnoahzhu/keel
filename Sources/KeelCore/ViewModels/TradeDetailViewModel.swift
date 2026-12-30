import Foundation
import KeelDomain
import KeelStorage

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
    public var pausedTapePrints: [TradePrint]?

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
        pausedTapePrints: [TradePrint]? = nil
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
        self.pausedTapePrints = pausedTapePrints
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
    /// Instead of a print: from when to when the prints are missing (`A116`).
    public var gapText: String?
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

/// Full article reader inside the `News` tab (`detail.js` `reader`, shared with Peek `A239`).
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
    public let isLoading: Bool
    public let isNoticeParagraph: Bool

    public init(
        id: String,
        providerCode: String,
        providerName: String,
        cleanHeadline: String,
        metadataLine: String,
        relatedSymbolsLine: String,
        paragraphs: [String],
        dayOffset: Int,
        minuteET: Int,
        isLoading: Bool = false,
        isNoticeParagraph: Bool = false
    ) {
        self.id = id
        self.providerCode = providerCode
        self.providerName = providerName
        self.cleanHeadline = cleanHeadline
        self.metadataLine = metadataLine
        self.relatedSymbolsLine = relatedSymbolsLine
        self.paragraphs = paragraphs
        self.dayOffset = dayOffset
        self.minuteET = minuteET
        self.isLoading = isLoading
        self.isNoticeParagraph = isNoticeParagraph
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        providerCode = try c.decode(String.self, forKey: .providerCode)
        providerName = try c.decode(String.self, forKey: .providerName)
        cleanHeadline = try c.decode(String.self, forKey: .cleanHeadline)
        metadataLine = try c.decode(String.self, forKey: .metadataLine)
        relatedSymbolsLine = try c.decode(String.self, forKey: .relatedSymbolsLine)
        paragraphs = try c.decode([String].self, forKey: .paragraphs)
        dayOffset = try c.decode(Int.self, forKey: .dayOffset)
        minuteET = try c.decode(Int.self, forKey: .minuteET)
        isLoading = try c.decodeIfPresent(Bool.self, forKey: .isLoading) ?? false
        isNoticeParagraph = try c.decodeIfPresent(Bool.self, forKey: .isNoticeParagraph) ?? false
    }
}

/// IB system or exchange bulletin surfaced in the `News` tab (`liveBulletins`).
public struct TradeBulletinViewModel: Sendable, Hashable, Codable, Identifiable {
    public let id: String
    public let kind: ExchangeBulletinKind
    public let title: String
    public let body: String
    public let timestampLabel: String
}

extension TradeDetailViewModel {
    /// A bulletin of IBKR has no headline of its own: Keel takes the beginning of its text. What the headline says is not said again.
    static func bulletinWords(title: String, text: String) -> (title: String, body: String) {
        let (title, text) = (stripIBHeadlineMetadata(title), stripIBHeadlineMetadata(text))
        guard !title.isEmpty, text.hasPrefix(title) else { return (title.isEmpty ? text : title, title.isEmpty ? "" : text) }
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return (lines.first ?? title, lines.dropFirst().joined(separator: " "))
    }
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
                resolvedContract = brokerContract(forSymbol: norm)
                baseSymbol = norm
            }
        } else {
            baseSymbol = navigation.activeSymbol
            resolvedContract = brokerContract(forSymbol: baseSymbol)
        }

        let currentTD = currentReferenceTradeDate()
        let fillGroups = shownFillGroups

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
        let act = LoggedAct(log, "select-trade-detail-tab", ["tab": String(describing: tab)]); defer { act.end() }
        tradeDetailState.activeTab = tab
        notifyT16StateChanged()
    }

    /// Clicks a bid or ask level in the `Book` ladder, setting the side and the limit price in `OrderDraft` without ever transmitting an order (`detail.js` `lv.pick`).
    @discardableResult
    public func clickOrderBookLevel(
        side: TradeOrderBookRowViewModel.Side,
        price: Double,
        symbol explicitSymbol: String? = nil
    ) -> Bool {
        let act = LoggedAct(log, "click-order-book-level",
            ["side": String(describing: side), "price": price, "explicitSymbol": explicitSymbol]
        ); defer { act.end() }
        guard !isReviewBeingSent else { return act.no("!isReviewBeingSent") }
        let sym = explicitSymbol.flatMap { try? Contract.normalizeUSSymbol($0) } ?? navigation.activeSymbol
        let gate = currentTradeGate(forSymbol: sym)
        guard gate.isAllowed else {
            raiseT16GateAlert(gate)
            return act.no()
        }
        guard price.isFinite, price > 0.0,
              let contract = brokerContract(forSymbol: sym) ?? (try? Contract.stock(sym)),
              contract.isTradable else {
            return act.no("price.isFinite, price > 0.0, let contract = brokerContract(forSymbol: sym) ?? (try? Con...")
        }
        registerT16Contract(contract)

        let orderSide: OrderSide = (side == .ask) ? .buy : .sell
        let snapped = OrderPriceGrid.snap(price, contract: contract, rule: priceRule(of: contract))

        let isOpen = activeOrderDraft.map { $0.contract.symbol == sym && !$0.isOption && !$0.isCombo } ?? false
        if !isOpen, activeOrderDraft != nil {
            closeOrderWindowParkingDraft()
        }
        // An open or a kept draft goes on with the side and the price that were clicked; that price does not follow the market from then on.
        if let existing = isOpen ? activeOrderDraft : parkedOrderDraftsByKey[contract.id] {
            let quote = quote(for: contract)
            var switched = existing.switchingMenuType(to: .limit, quote: quote).draft
            switched.limitPrice = snapped
            switched.rememberedLimitPrice = snapped
            switched.proposedPrices.remove(.limit)
            switched.isTouched = true
            switched = turned(switched, to: orderSide)
            if isOpen {
                replaceT16ActiveOrderDraft(switched)
            } else {
                activateT16OrderDraft(switched, removeParkedKey: contract.id, kept: existing)
            }
        } else {
            let draft = OrderDraft(
                contract: contract,
                side: orderSide,
                orderType: "LMT",
                sizeMode: settings.defaultQuantityMode,
                quantity: 100,
                riskDollars: settings.riskPerTrade(in: shownAccount),
                limitPrice: snapped,
                tif: settings.defaultTimeInForce,
                tradingHours: OrderDraft.resolvedDefaultHours(settings.defaultTradingHours, for: contract, schedule: orderSchedule(of: contract)),
                isTouched: true,
                rememberedLimitPrice: snapped
            )
            activateT16OrderDraft(draft, removeParkedKey: contract.id, isProposal: true)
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
                tradeDetailState.isTapeHovered = true
                tradeDetailState.pausedTapeSymbol = sym
                tradeDetailState.pausedTapePrints = brokerContract(forSymbol: sym).flatMap { market.trades($0).value } ?? []
            }
        } else {
            tradeDetailState.isTapeHovered = false
            tradeDetailState.pausedTapeSymbol = nil
            tradeDetailState.pausedTapePrints = nil
        }
        notifyT16StateChanged()
    }

    // MARK: - News Provider Filter, Article Reader, & Activity Actions

    public func setTradeNewsProviderFilter(_ providerCode: String?) {
        let act = LoggedAct(log, "set-trade-news-provider-filter", ["providerCode": providerCode]); defer { act.end() }
        let cleaned = providerCode?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        tradeDetailState.selectedNewsProviderCode = (cleaned?.isEmpty == false) ? cleaned : nil
        notifyT16StateChanged()
    }

    /// Builds a `TradeNewsArticleReaderViewModel` shared by both Trade and Peek (`A239` P2).
    internal func makeNewsArticleReaderViewModel(
        id: String,
        providerCode: String,
        providerName: String,
        timestamp: Date,
        timeLabel: String,
        headline: String,
        relatedSymbols: [String],
        paragraphs: [String],
        isLoading: Bool = false,
        isNoticeParagraph: Bool = false
    ) -> TradeNewsArticleReaderViewModel {
        let dayNames = WorkspaceDayNames(language: localizer.language)
        let localToday = localizer.clock.wallTime(of: clock.now).date
        let cleanHead = TradeDetailViewModel.stripIBHeadlineMetadata(headline)
        let wall = EasternWallTime(date: timestamp)
        let localWall = localizer.clock.wallTime(of: timestamp)
        let dayPrefix = localWall.date == localToday
            ? ""
            : dayNames.date(localWall.date) + localizer.string("ticket.sentence.separator")
        let timePart = localizer.clock.isDefault
            ? explained("\(timeLabel) ET")
            : localizer.formattedTimeWithZone(of: timestamp)
        let meta = "\(providerName) \u{00B7} \(dayPrefix)\(timePart)"
        return TradeNewsArticleReaderViewModel(
            id: id,
            providerCode: providerCode,
            providerName: providerName,
            cleanHeadline: cleanHead,
            metadataLine: meta,
            relatedSymbolsLine: relatedSymbols.joined(separator: " \u{00B7} "),
            paragraphs: paragraphs,
            dayOffset: replayDayIndex(of: wall.calendarDate),
            minuteET: wall.minuteOfDay,
            isLoading: isLoading,
            isNoticeParagraph: isNoticeParagraph
        )
    }

    /// Opens a news headline into the full article reader and marks it read (`detail.js` `dtOpen`, shared loader `A239`).
    @discardableResult
    public func openNewsArticle(id articleId: String) async -> Bool {
        let act = LoggedAct(log, "open-news-article", ["articleId": articleId]); defer { act.end() }
        let trimmed = articleId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return act.no("!trimmed.isEmpty") }
        let matchedHeadline = mergedHeadlines(forSymbol: navigation.activeSymbol).first(where: {
            $0.id == trimmed || $0.articleId == trimmed
        })
        let resolvedArticleId = matchedHeadline?.articleId ?? trimmed
        let providerCode = matchedHeadline?.providerCode ?? ""

        tradeArticleLoadToken &+= 1
        let myToken = tradeArticleLoadToken

        let outcome = await loadNewsArticle(
            headline: matchedHeadline,
            providerCode: providerCode,
            articleId: resolvedArticleId
        )
        guard tradeArticleLoadToken == myToken else { return act.no("superseded") }

        let loaded: NewsArticleBody
        switch outcome {
        case .loaded(let body):
            loaded = body
        case .noText(let sentence):
            // The reader opens all the same and says in one sentence why IB gives no text.
            guard let matchedHeadline else { return act.no() }
            loaded = Self.articleWithoutText(of: matchedHeadline, sentence: sentence)
        }

        tradeDetailState.activeTab = .news
        tradeDetailState.openArticleId = loaded.id
        tradeDetailState.loadedArticle = loaded
        tradeDetailState.selectedHeadlineId = matchedHeadline?.id ?? loaded.id
        tradeDetailState.readArticleIds.insert(matchedHeadline?.id ?? loaded.id)
        if let matchedHeadline {
            tradeDetailState.readArticleIds.insert(matchedHeadline.articleId)
        }
        tradeDetailState.readArticleIds.insert(loaded.id)
        tradeDetailState.readArticleIds.insert(loaded.articleId)
        notifyT16StateChanged()
        return true
    }

    public func closeNewsArticle() {
        let act = LoggedAct(log, "close-news-article"); defer { act.end() }
        tradeArticleLoadToken &+= 1
        guard tradeDetailState.openArticleId != nil || tradeDetailState.loadedArticle != nil else { act.no("tradeDetailState.openArticleId != nil || tradeDetailState.loadedArticle != nil"); return }
        tradeDetailState.openArticleId = nil
        tradeDetailState.loadedArticle = nil
        notifyT16StateChanged()
    }

    public func setNewsArticleRead(id: String, isRead: Bool) {
        let act = LoggedAct(log, "set-news-article-read", ["id": id, "isRead": isRead]); defer { act.end() }
        if isRead {
            tradeDetailState.readArticleIds.insert(id)
        } else {
            tradeDetailState.readArticleIds.remove(id)
            for h in mergedHeadlines(forSymbol: navigation.activeSymbol) where h.id == id || h.articleId == id {
                tradeDetailState.readArticleIds.remove(h.id)
                tradeDetailState.readArticleIds.remove(h.articleId)
            }
        }
        notifyT16StateChanged()
    }

    public func markOpenNewsArticleUnreadAndClose() {
        let act = LoggedAct(log, "mark-open-news-article-unread-and-close"); defer { act.end() }
        tradeArticleLoadToken &+= 1
        if let openId = tradeDetailState.openArticleId {
            tradeDetailState.readArticleIds.remove(openId)
        }
        if let selId = tradeDetailState.selectedHeadlineId {
            tradeDetailState.readArticleIds.remove(selId)
        }
        if let loaded = tradeDetailState.loadedArticle {
            tradeDetailState.readArticleIds.remove(loaded.id)
            tradeDetailState.readArticleIds.remove(loaded.articleId)
        }
        tradeDetailState.openArticleId = nil
        tradeDetailState.loadedArticle = nil
        notifyT16StateChanged()
    }

    @discardableResult
    public func replayNewsArticleMoment(id articleId: String) -> Bool {
        let act = LoggedAct(log, "replay-news-article-moment", ["articleId": articleId]); defer { act.end() }
        if let open = tradeDetailState.loadedArticle, open.id == articleId || open.articleId == articleId {
            return act.said(enterReplay(at: open.timestamp))
        }
        if let h = mergedHeadlines(forSymbol: navigation.activeSymbol).first(where: { $0.id == articleId || $0.articleId == articleId }) {
            return act.said(enterReplay(at: h.timestamp))
        }
        return act.no()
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
        let act = LoggedAct(log, "replay-activity-moment", ["dayOffset": dayOffset, "minuteET": minuteET]); defer { act.end() }
        return act.said(enterReplay(on: calendarDate(atReplayDayIndex: dayOffset), minuteET: minuteET))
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

    private var emptyFactsTab: TradeFactsViewModel {
        TradeFactsViewModel(
            sections: [],
            tradingHoursCoverageBar: SessionSchedule.usEquities.coverage(
                for: .regular,
                tradeDate: liveTradeDate,
                now: clock.now
            ),
            bannerNotes: []
        )
    }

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
        let underlying = isOption ? brokerContract(forSymbol: baseSymbol) : contract
        let facts = underlying.map(market.facts) ?? market.facts(baseSymbol)
        let isIndex = (underlying?.kind == .index)
        let quote = underlying.flatMap { self.quote(for: $0) }
        let dp = isIndex ? 2 : KeelFormat.priceDecimals(quote?.last ?? quote?.bid ?? quote?.previousClose)

        let isDisconnected = !connectionState.isConnected && !replayEngine.isReplaying
        let shownStanding = replayEngine.isReplaying ? nil : contract.flatMap { self.quote(for: $0) }?.standstill
        let isFrozen = isDisconnected || shownStanding != nil
        let frozenText = isDisconnected ? frozenLine() : shownStanding.map { localizer.standingMark($0, now: clock.now) }
        let bannerNotes: [String]
        if replayEngine.isReplaying {
            bannerNotes = [replayedBookNote]
        } else if dataBudget.isPausedByCompetingSession, !isDisconnected {
            // The rows of the book and the last trades stand still too, and this is why.
            bannerNotes = [localizer.words(.takenByAnotherSession)]
        } else if let frozenText {
            bannerNotes = [frozenText]
        } else {
            bannerNotes = []
        }

        let wideSplit = box.width >= 600.0
        let contentHeight = max(0.0, box.height - Double(KeelStore.tradeDetailTabsHeight))
        let bookWidth = wideSplit ? min(420.0, (box.width * 0.52).rounded()) : box.width
        let bookHeight = wideSplit ? contentHeight : (contentHeight * 0.6).rounded()
        let tapeHeight = wideSplit ? contentHeight : max(0.0, contentHeight - bookHeight - 1.0)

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
                facts: facts,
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
                facts: facts,
                quote: quote,
                decimals: dp,
                tapeHeight: tapeHeight,
                bannerNotes: replayEngine.isReplaying ? [replayedTapeNote] : bannerNotes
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
                facts: facts,
                quote: quote,
                decimals: dp,
                isFrozen: isFrozen,
                frozenNote: frozenText
            )
        } else {
            factsVM = emptyFactsTab
        }

        let activityVM: TradeActivityViewModel
        if !onlyActiveTab || activeTab == .activity {
            activityVM = buildActivity(
                baseSymbol: baseSymbol,
                contract: contract,
                facts: facts,
                fillGroups: fillGroups,
                currentTradeDate: currentTradeDate
            )
        } else {
            activityVM = Self.emptyActivityTab
        }

        let title: String
        if isOption, let contract {
            title = engineText.contractLabel(contract)
        } else if let name = facts.value?.contract.name ?? contract?.name {
            title = "\(baseSymbol) \u{00B7} \(name)"
        } else {
            title = baseSymbol
        }

        return TradeDetailViewModel(
            symbol: contract.map { engineText.contractLabel($0) } ?? baseSymbol,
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

    /// Where no row stands, nothing stands still either; a replay is said all the same.
    private func notesWithoutRows(_ notes: [String]) -> [String] { replayEngine.isReplaying ? notes : [] }

    /// Asked and not answered yet: said in words, like the order book beside it. The first trades come from IBKR's history, which can take
    /// many seconds.
    private func whyNoTrades(of contract: Contract?, reading: MarketReading<[TradePrint]>) -> String {
        let why = whyNoRows(of: contract)
        return why == KeelFormat.emDash && reading.isWaiting ? localizer.string("detail.tape.loading") : why
    }

    func whyNoRows(of contract: Contract?) -> String {
        if let why = priceReason(for: contract) { return localizer.sentence(why, now: clock.now) }
        return connectionState.isConnected || replayEngine.isReplaying ? KeelFormat.emDash : noConnectionText
    }

    private func buildOrderBook(
        baseSymbol: String,
        contract: Contract?,
        isOption: Bool,
        isIndex: Bool,
        facts: MarketReading<ContractMetadata>,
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
                bannerNotes: notesWithoutRows(bannerNotes),
                asksTop: [],
                bids: [],
                spreadText: nil,
                footerLines: []
            )
        }

        let reading: MarketReading<OrderBookSnapshot> = isIndex ? .waiting : (contract.map(market.book) ?? .waiting)
        guard let rawBook = reading.value, !(rawBook.bids.isEmpty && rawBook.asks.isEmpty) else {
            let sentence: String
            if isIndex {
                sentence = localizer.string("tradeDetail.noIndexBook")
            } else if let error = reading.error ?? facts.error {
                sentence = refusalText(for: error)
            } else if let empty = reading.value {
                sentence = empty.note.map(bookNote) ?? localizer.string("tradeDetail.noBook")
            } else {
                // Asked and not answered yet: said in words, a dash looks like an answer (A111).
                let why = whyNoRows(of: contract)
                sentence = why == KeelFormat.emDash ? localizer.string("detail.book.loading") : why
            }
            return TradeOrderBookViewModel(
                isSideBySideWideLayout: wideLadder,
                isFullDepthSubscribed: false,
                isDelayed: isDelayed,
                isUnavailable: true,
                unavailableMessage: sentence,
                bannerNotes: notesWithoutRows(bannerNotes),
                asksTop: [],
                bids: [],
                spreadText: nil,
                footerLines: []
            )
        }

        // After a reconnection the rows of before stand here until the new ones come, some seconds later.
        let isOfBefore = lastOutageRecovery.map { reading.asOf ?? .distantFuture < $0.restoredAt } == true
        let bannerNotes = isOfBefore && bannerNotes.isEmpty ? [localizer.string("common.frozen")] : bannerNotes
        let avail = max(0.0, bookHeight - 56.0 - Double(bannerNotes.count) * 18.0)
        let spreadH = (!rawBook.bids.isEmpty && !rawBook.asks.isEmpty) ? 26.0 : 0.0
        let footerH = Double(wideLadder ? 3 : 5) * 16.0 + 14.0
        let pairH = wideLadder ? 24.0 : 48.0
        let rowsAvail: Double
        if avail - spreadH - footerH >= pairH {
            rowsAvail = avail - spreadH - footerH
        } else if avail - spreadH >= pairH {
            rowsAvail = avail - spreadH
        } else {
            rowsAvail = avail
        }
        let maxVisibleLevels = max(1, min(10, Int(floor(rowsAvail / pairH))))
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
            let pxText = KeelFormat.price(row.price, upTo: dp)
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
                KeelFormat.price(spread, upTo: dp),
                KeelFormat.decimal(spreadPct, decimals: 3)
            )
        } else {
            spreadText = nil
        }

        // The rows of the book do not know the best price of the market when the account lacks the depth of an exchange: only IBKR's
        // own ticks name the venues, and without them there is no line (`A92`).
        let venuesLine = contract.flatMap { venuesLine(of: $0) }

        var allBookVenues: [String] = []
        for lvl in (rawBook.bids + rawBook.asks) {
            let v = TradeDetailViewModel.venueDisplayName(lvl.marketMaker)
            if !allBookVenues.contains(v) { allBookVenues.append(v) }
        }
        // Which exchanges give no depth is IB's own sentence (2152).
        let sourceLine = rawBook.note.map(bookNote)
            ?? (rawBook.isFullDepthSubscribed
                ? localizer.format("tradeDetail.smartBookFrom", localizer.list(allBookVenues))
                : localizer.string("tradeDetail.topOfBookOnly"))

        let usedDepth = dataBudget.depthLinesUsed
        let limitDepth = max(1, dataBudget.depthLinesLimit)
        let budgetLine = localizer.format("tradeDetail.depthLinesShared", usedDepth, limitDepth)

        let footers: [TradeOrderBookFooterLineViewModel] = (venuesLine.map {
            [TradeOrderBookFooterLineViewModel(id: "venues", text: $0, tooltip: localizer.string("tradeDetail.tip.venues"))]
        } ?? []) + [
            TradeOrderBookFooterLineViewModel(
                id: "source",
                text: sourceLine,
                tooltip: rawBook.note != nil || !rawBook.isFullDepthSubscribed
                    ? localizer.string("tradeDetail.tip.depthSubscription")
                    : localizer.string("tradeDetail.tip.depthSmart")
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
        facts: MarketReading<ContractMetadata>,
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
        let isHalted = quote?.isHaltedNow == true

        if isOption {
            return TradeTapeViewModel(
                isPausedOnHover: paused,
                caption: caption,
                queuedPrintsCount: 0,
                isHalted: isHalted,
                isDelayed: isDelayed,
                isUnavailable: true,
                unavailableMessage: localizer.string("detail.noOptionTape"),
                bannerNotes: notesWithoutRows(bannerNotes),
                rows: []
            )
        }
        if isIndex {
            return TradeTapeViewModel(
                isPausedOnHover: paused,
                // An index has no trades, so no lines of them either (A122).
                caption: "",
                queuedPrintsCount: 0,
                isHalted: isHalted,
                isDelayed: isDelayed,
                isUnavailable: true,
                unavailableMessage: localizer.string("detail.noIndexTape"),
                bannerNotes: notesWithoutRows(bannerNotes),
                rows: []
            )
        }

        let isWaitingToAsk = contract.map(market.isWaitingToAskForTrades) ?? false
        let bannerNotes = bannerNotes + (isWaitingToAsk ? [localizer.string("detail.tapeWaits")] : [])
        let reading = contract.map(market.trades) ?? .waiting
        let arrived = reading.value ?? []
        let sourcePrints: [TradePrint]
        let queuedCount: Int
        if paused, let frozenPrints = tradeDetailState.pausedTapePrints {
            sourcePrints = frozenPrints
            queuedCount = Self.printsArrived(in: arrived, since: frozenPrints)
        } else {
            sourcePrints = arrived
            queuedCount = 0
        }
        guard !sourcePrints.isEmpty else {
            return TradeTapeViewModel(
                isPausedOnHover: paused,
                caption: caption,
                queuedPrintsCount: queuedCount,
                isHalted: isHalted,
                isDelayed: isDelayed,
                isUnavailable: true,
                unavailableMessage: (reading.error ?? facts.error).map { refusalText(for: $0) }
                    ?? tapeAwayNote ?? (isWaitingToAsk ? localizer.string("detail.tapeWaits") : whyNoTrades(of: contract, reading: reading)),
                bannerNotes: notesWithoutRows(isWaitingToAsk ? Array(bannerNotes.dropLast()) : bannerNotes),
                rows: []
            )
        }

        let top = 56.0 + Double(bannerNotes.count) * 18.0
        let avail = max(0.0, tapeHeight - top)
        let rowsAvail = avail >= 24.0 + 22.0 ? avail - 22.0 : avail
        let visibleCount = max(1, min(50, Int(floor(rowsAvail / 24.0))))

        let currentTradeDate = currentReferenceTradeDate()
        let rows: [TradeTapePrintRowViewModel] = Array(Array(sourcePrints.prefix(visibleCount)).enumerated().flatMap { idx, p in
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
            case .unknown:
                glyph = ""
                word = localizer.string("tradeDetail.beforeBidAsk")
                tone = .neutral
            }

            let timeWithSeconds = localizer.formattedTime(of: p.timestamp, relativeTo: currentTradeDate, seconds: true)
            let pxFormatted = KeelFormat.price(p.price, upTo: dp)
            let session = p.session.flatMap(SessionKind.init(rawValue:))
            let sessionSuffix = session.flatMap { $0 == .regular ? nil : " \u{00B7} \(phraseBook.sessionName($0))" } ?? ""

            let row = TradeTapePrintRowViewModel(
                id: "print:\(idx):\(p.timestamp.timeIntervalSince1970)",
                timeText: timeWithSeconds,
                price: p.price,
                priceWithGlyphText: glyph.isEmpty ? pxFormatted : "\(glyph) \(pxFormatted)",
                sideGlyph: glyph,
                sideWord: word,
                tone: tone,
                colorRole: tone.colorRole(riseAndFall: settings.riseAndFall),
                size: p.size,
                sizeText: KeelFormat.integer(p.size),
                venueName: TradeDetailViewModel.venueDisplayName(p.venue),
                tooltip: "\(word)\(sessionSuffix)"
            )
            // The newest print stands on top: what is missing before it stands below it.
            return [row] + (p.missingSince.map { [tapeGapRow(from: $0, to: p.timestamp)] } ?? [])
        }.prefix(visibleCount))

        var notes = bannerNotes
        let refTimestamp = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let sched = facts.value?.schedule ?? .usEquities
        if sched.session(at: refTimestamp) == .closed, let latest = sourcePrints.first {
            if localizer.clock.isDefault {
                let wall = EasternWallTime(date: latest.timestamp)
                notes.append(localizer.format("trade.lastTradeAtET", wall.timeLabel))
            } else {
                notes.append(localizer.format("time.trade.lastTradeAt", localizer.formattedTimeWithZone(of: latest.timestamp)))
            }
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
        for item in market.headlines(baseSymbol).value ?? [] where seen.insert(item.id).inserted {
            combined.append(item)
        }
        combined.removeAll { !isKnownYet($0.timestamp) }
        combined.sort { $0.timestamp > $1.timestamp }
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
        for prov in market.newsProviders().value ?? [] {
            filters.append(
                TradeNewsProviderFilterViewModel(
                    id: prov.code,
                    providerCode: prov.code,
                    title: prov.name,
                    isSelected: selectedProvider == prov.code
                )
            )
        }

        let isIndex = equityOrIndexContract(forSymbol: baseSymbol)?.kind == .index
        let allForSymbol = isIndex ? [] : mergedHeadlines(forSymbol: baseSymbol)
        let filtered = allForSymbol.filter { item in
            guard let selectedProvider else { return true }
            return item.providerCode == selectedProvider
        }

        // Headlines about the symbol first, then the market's, each newest first (`keel-data.js` `news`).
        let isAbout = { (n: NewsHeadline) in n.directlyMentionsQuerySymbol || n.relatedSymbols.contains(baseSymbol) }
        let ordered = filtered.filter(isAbout) + filtered.filter { !isAbout($0) }
        // Below the symbol's own ones the times begin anew: the word of the preview says which those are (A111). It also stands when the symbol
        // has none of its own: otherwise the news of the market would look like news about it.
        let marketTag = " \u{00B7} \(localizer.string("peek.news.marketTag"))"

        let localToday = localizer.clock.wallTime(of: clock.now).date
        let headlineRows: [TradeNewsHeadlineRowViewModel] = ordered.map { n in
            let cleanTitle = TradeDetailViewModel.stripIBHeadlineMetadata(n.headline)
            let wall = EasternWallTime(date: n.timestamp)
            let localWall = localizer.clock.wallTime(of: n.timestamp)
            let dayPrefix = localWall.date == localToday ? "" : dayNames.date(localWall.date) + localizer.string("ticket.sentence.separator")
            let timePart = localizer.clock.isDefault
                ? explained("\(n.timeLabel) ET")
                : localizer.formattedTimeWithZone(of: n.timestamp)
            let meta = "\(dayPrefix)\(timePart) \u{00B7} \(n.providerName)\(isAbout(n) ? "" : marketTag)"
            let isRead = tradeDetailState.readArticleIds.contains(n.id)
                || tradeDetailState.readArticleIds.contains(n.articleId)
            return TradeNewsHeadlineRowViewModel(
                id: n.id,
                articleId: n.articleId,
                providerCode: n.providerCode,
                providerName: n.providerName,
                cleanHeadline: cleanTitle,
                metadataLine: meta,
                dayOffset: replayDayIndex(of: wall.calendarDate),
                minuteET: wall.minuteOfDay,
                isRead: isRead,
                isSelected: tradeDetailState.selectedHeadlineId == n.id,
                directlyMentionsSymbol: isAbout(n)
            )
        }

        let readerVM: TradeNewsArticleReaderViewModel?
        if let openId = tradeDetailState.openArticleId,
           let body = tradeDetailState.loadedArticle, body.id == openId, isKnownYet(body.timestamp) {
            // Plain text already (`NewsArticleText` at the broker): only the metadata of IB's wire is left to take away.
            let cleanParagraphs = body.paragraphs.map(TradeDetailViewModel.stripIBHeadlineMetadata).filter { !$0.isEmpty }
            let paragraphs = cleanParagraphs.isEmpty
                ? [localizer.string("tradeDetail.refused.headlineOnly")]
                : cleanParagraphs
            readerVM = makeNewsArticleReaderViewModel(
                id: body.id,
                providerCode: body.providerCode,
                providerName: body.providerName,
                timestamp: body.timestamp,
                timeLabel: body.timeLabel,
                headline: body.headline,
                relatedSymbols: body.relatedSymbols,
                paragraphs: paragraphs,
                isNoticeParagraph: cleanParagraphs.isEmpty
            )
        } else {
            readerVM = nil
        }

        let bulletinVMs: [TradeBulletinViewModel] = liveBulletins.filter { isKnownYet($0.timestamp) }.map { b in
            let wall = EasternWallTime(date: b.timestamp)
            let localWall = localizer.clock.wallTime(of: b.timestamp)
            let dayPrefix = localWall.date == localToday
                ? localizer.string("portfolio.range.today")
                : dayNames.date(localWall.date)
            // A title that is the beginning of the text, or only the exchange, is not said beside it (`A84`, `A103`).
            let sentence = BulletinNotice.sentence(of: BulletinNotice.item(for: b))
            let (title, body) = TradeDetailViewModel.bulletinWords(title: sentence ?? b.title, text: sentence ?? b.text)
            let stamp = localizer.clock.isDefault
                ? localizer.format("portfolio.dayAndTimeET", dayPrefix, KeelFormat.timeOfDay(minute: wall.minuteOfDay))
                : localizer.format("time.dayAndTime", dayPrefix, localizer.formattedTimeWithZone(of: b.timestamp))
            return TradeBulletinViewModel(
                id: b.id,
                kind: b.kind,
                title: title,
                body: body,
                timestampLabel: stamp
            )
        }

        let emptyMsg: String?
        if !headlineRows.isEmpty {
            emptyMsg = nil
        } else if isIndex {
            emptyMsg = localizer.string("news.noneForIndex")
        } else {
            switch market.headlines(baseSymbol) {
            case .ready: emptyMsg = localizer.format("tradeDetail.newsEmpty", baseSymbol)
            case .waiting: emptyMsg = historyAwayNote ?? KeelFormat.emDash
            case .refused(let error): emptyMsg = refusalText(for: error)
            }
        }

        return TradeNewsViewModel(
            // Below stand the general headlines while those of the symbol cannot come (`A110`).
            caption: (isIndex || headlineRows.isEmpty || market.headlines(baseSymbol).isReady ? nil : historyAwayNote)
                ?? localizer.string("tradeDetail.newsCaption"),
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
        facts: MarketReading<ContractMetadata>,
        quote: Quote?,
        decimals dp: Int,
        isFrozen: Bool,
        frozenNote: String?
    ) -> TradeFactsViewModel {
        var sections: [TradeFactSectionViewModel] = []
        let isOption = (contract?.kind == .option)
        let meta = facts.value
        // An option's own hours and price step are facts of the option, not of its underlying.
        let ownMeta = isOption ? contract.flatMap { market.facts($0).value } : meta
        let underlying = meta?.contract ?? (isOption ? brokerContract(forSymbol: baseSymbol) : contract)
        // IBKR names the price step of a contract; until it has, there is none to show.
        let priceStep = ownMeta.map {
            localizer.format("tradeDetail.fact.fromIBKR", KeelFormat.priceDistance($0.contract.minTick))
        } ?? KeelFormat.emDash
        let isIndex = !isOption && underlying?.kind == .index
        let isETF = !isOption && underlying?.kind == .etf
        let lastPx = quote?.last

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
        if !isOption, let reasons = meta?.ineligibilityReasons, !reasons.isEmpty {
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
            let dte = OptionExpiryTime.daysLeft(until: expiryTD, at: momentOnScreen)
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
                            value: "\(baseSymbol) \(KeelFormat.price(lastPx))",
                            link: baseSymbol
                        ),
                        makeRow(id: "opt:mult", label: localizer.string("tradeDetail.fact.multiplier"), value: localizer.format("tradeDetail.fact.sharesPerContract", "\(opt.multiplier)")),
                        makeRow(id: "opt:dte", label: localizer.string("portfolio.col.daysToExpiry"), value: String(dte)),
                        makeRow(id: "opt:mark", label: localizer.string("tradeDetail.fact.mark"), value: KeelFormat.price(markVal, isOption: true), tooltip: localizer.string("tradeDetail.tip.mark")),
                        makeRow(id: "opt:greeks", label: "\(localizer.string("portfolio.col.delta")) \u{00B7} \(localizer.string("portfolio.col.theta").lowercased())", value: greeksText, tooltip: localizer.string("tradeDetail.tip.greeks")),
                        makeRow(id: "opt:step", label: localizer.string("tradeDetail.fact.priceStep"), value: priceStep)
                    ]
                )
            )
        } else {
            let lo = replayEngine.isReplaying ? quote?.week52Low : (quote?.week52Low ?? meta?.week52Low)
            let hi = replayEngine.isReplaying ? quote?.week52High : (quote?.week52High ?? meta?.week52High)
            var markPosition: Double?
            if let lo, let hi, let lastPx {
                let pctPos = ChartGeometry.rangePosition(low: lo, high: hi, value: lastPx) * 100.0
                markPosition = (pctPos * 100.0).rounded() / 100.0
            }
            let hasRange = lo != nil && hi != nil
            var priceRows: [TradeFactRowViewModel] = [
                makeRow(
                    id: "price:52w",
                    label: localizer.string("tradeDetail.fact.52wkRange"),
                    value: hasRange
                        ? "\(KeelFormat.price(lo, upTo: dp)) \u{2013} \(KeelFormat.price(hi, upTo: dp))"
                        : KeelFormat.emDash,
                    tooltip: localizer.string("tradeDetail.tip.52wkRange"),
                    isRange: hasRange,
                    lo: hasRange ? KeelFormat.price(lo, upTo: dp) : nil,
                    hi: hasRange ? KeelFormat.price(hi, upTo: dp) : nil,
                    markPct: markPosition
                )
            ]
            // Nobody has seen IBKR send this figure yet: the row comes with it (`A92`).
            if isETF, let nav = quote?.indicativeNAV, nav > 0.0, let lastPx, lastPx > 0.0 {
                let premium = ((lastPx / nav) - 1.0) * 100.0
                priceRows.append(
                    makeRow(
                        id: "price:nav",
                        label: localizer.string("tradeDetail.fact.indicativeNAV"),
                        value: localizer.format(
                            "tradeDetail.fact.navPremium",
                            KeelFormat.decimal(nav, decimals: 2),
                            KeelFormat.percent(premium, decimals: 2, signed: true)
                        ),
                        tooltip: localizer.string("tradeDetail.tip.nav")
                    )
                )
            }
            sections.append(TradeFactSectionViewModel(id: "price", title: localizer.string("tradeDetail.factSection.price"), rows: priceRows))

            if !isIndex {
                let vol = quote?.volume
                let avgVol = quote?.averageVolume ?? meta?.averageVolume
                let pctClause: String
                if let vol, let avgVol, avgVol > 0, !replayEngine.isReplaying {
                    // The first shares of a day are no "0% of usual".
                    let pct = Int(((Double(vol) / Double(avgVol)) * 100.0).rounded())
                    pctClause = pct == 0 ? "" : localizer.format("tradeDetail.fact.pctOfUsual", pct)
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
                                value: "\(vol.map { KeelFormat.volume($0) } ?? KeelFormat.emDash)\(pctClause)",
                                tooltip: localizer.string("tradeDetail.tip.volume")
                            ),
                            makeRow(
                                id: "vol:avg",
                                label: localizer.string("tradeDetail.fact.avgVol90d"),
                                value: replayEngine.isReplaying ? KeelFormat.emDash : avgVol.map { KeelFormat.volume($0) } ?? KeelFormat.emDash,
                                tooltip: localizer.string("tradeDetail.tip.fromIBKR")
                            )
                        ]
                    )
                )
            }

            do {
                // Those of now say nothing of a past moment; the preview leaves them out too (`A110`).
                let ofNow = replayEngine.isReplaying ? nil : underlying
                let implied = ofNow.flatMap { newestVolatility(of: $0, kind: .implied) }
                let realized = ofNow.flatMap { newestVolatility(of: $0, kind: .realized) }
                let percentText = { (value: Double?) in
                    value.map { "\(KeelFormat.decimal($0 * 100.0, decimals: 1))%" } ?? KeelFormat.emDash
                }
                var volRows: [TradeFactRowViewModel] = []
                if !isIndex {
                    volRows.append(
                        makeRow(
                            id: "vlt:iv",
                            label: localizer.string("tradeDetail.fact.impliedIV"),
                            value: percentText(implied),
                            tooltip: localizer.string("tradeDetail.tip.impliedIV")
                        )
                    )
                }
                volRows.append(
                    makeRow(
                        id: "vlt:hv",
                        label: localizer.string("tradeDetail.fact.historicalHV"),
                        value: percentText(realized),
                        tooltip: localizer.string("tradeDetail.tip.historicalHV")
                    )
                )
                if !isIndex {
                    var spreadText = KeelFormat.emDash
                    var spreadTip = ""
                    if let implied, let realized {
                        spreadText = localizer.format(
                            "tradeDetail.fact.pointsSpread",
                            KeelFormat.signed((implied - realized) * 100.0, decimals: 1)
                        )
                        spreadTip = localizer.string(
                            implied > realized ? "tradeDetail.tip.pricesMoreMovement" : "tradeDetail.tip.pricesLessMovement"
                        )
                    }
                    volRows.append(
                        makeRow(
                            id: "vlt:diff",
                            label: localizer.string("tradeDetail.fact.ivAgainstHV"),
                            value: spreadText,
                            tooltip: spreadTip
                        )
                    )
                }
                // One line for all that comes from there: IV, HV and what it costs to borrow the shares.
                if let since = market.historySilentSince, !replayEngine.isReplaying {
                    volRows.append(
                        makeRow(
                            id: "vlt:away",
                            label: localizer.string("tradeDetail.fact.historyAway"),
                            value: localizer.format("tradeDetail.fact.noAnswerSince", localizer.moment(since, now: clock.now)),
                            tooltip: localizer.string("tradeDetail.tip.historyAway")
                        )
                    )
                }
                sections.append(TradeFactSectionViewModel(id: "volatility", title: localizer.string("tradeDetail.factSection.volatility"), rows: volRows))
            }

            if !isIndex {
                var eventRows: [TradeFactRowViewModel] = []
                let nextDividend = meta?.nextDividend(on: liveTradeDate) ?? .unknown
                if case .expected(let div) = nextDividend {
                    eventRows.append(
                        makeRow(
                            id: "evt:div",
                            label: localizer.string("tradeDetail.fact.nextDividend"),
                            value: "\(div.nextExTradeDate.map { dayNames.upcomingDay($0, today: liveTradeDate) } ?? dayNames.translated(div.nextExDate)) \u{00B7} \(KeelFormat.decimal(div.nextAmount, decimals: 2))",
                            tooltip: localizer.string("tradeDetail.tip.nextDividend")
                        )
                    )
                } else {
                    // Not sent yet is a dash; none is what IBKR said.
                    eventRows.append(
                        makeRow(
                            id: "evt:divNone", label: localizer.string("tradeDetail.fact.dividend"),
                            value: nextDividend == .none ? localizer.string("tradeDetail.fact.dividendNone") : KeelFormat.emDash
                        )
                    )
                }
                if !replayEngine.isReplaying, let coming = meta?.dividendReport?.nextTwelveMonths ?? meta?.dividend?.nextTwelveMonths, coming > 0.0,
                   let lastPx, lastPx > 0.0 {
                    eventRows.append(
                        makeRow(
                            id: "evt:yield",
                            label: localizer.string("tradeDetail.fact.yield12m"),
                            value: "\(KeelFormat.decimal((coming / lastPx) * 100.0, decimals: 2))%",
                            tooltip: localizer.string("tradeDetail.tip.yield")
                        )
                    )
                }
                if !isETF {
                    // What the scan does not find is not known: a dash.
                    let words = meta?.earnings.map { earn in
                        localizer.bracketed(
                            localizer.list([dayNames.translated(earn.shortLabel)] + (earn.timing.map { [$0.localizedLabel(using: localizer)] } ?? [])),
                            phraseBook.est
                        )
                    }
                    eventRows.append(
                        makeRow(
                            id: "evt:earn",
                            label: localizer.string("tradeDetail.fact.nextEarnings"),
                            value: words ?? KeelFormat.emDash,
                            tooltip: localizer.string("tradeDetail.tip.earnings")
                        )
                    )
                }
                sections.append(TradeFactSectionViewModel(id: "events", title: localizer.string("tradeDetail.factSection.events"), rows: eventRows))

                let shLvl = replayEngine.isReplaying ? nil : (quote?.shortableLevel ?? meta?.shortableLevel)
                let shShares = replayEngine.isReplaying ? nil : (quote?.shortableShares ?? meta?.shortableShares)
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
                    shWord = (replayEngine.isReplaying || meta == nil) ? KeelFormat.emDash : localizer.string("tradeDetail.fact.unknown")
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
                if !replayEngine.isReplaying, let fee = quote?.borrowFeeRate ?? meta?.borrowFeeRate {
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
        let resolvedContract = ownMeta?.contract ?? contract
        let schedule = ownMeta?.schedule ?? .usEquities
        let refTimestamp = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let wallNow = EasternWallTime(date: refTimestamp)
        let owningTD = schedule.tradeDate(wallTime: wallNow)

        // The figures of an auction stand here once IBKR has sent one, and nothing promises them before (`A92`).
        if !isIndex && !isOption, !replayEngine.isReplaying, let auction = quote?.extras.auction, auction.hasFigure,
           let open = schedule.regularOpenMinute(on: owningTD) {
            let isOpening = wallNow.calendarDate == owningTD && wallNow.minuteOfDay < open
            sections.append(TradeFactSectionViewModel(
                id: "auction", title: localizer.string("tradeDetail.factSection.auction"), rows: [
                    makeRow(
                        id: "auction:ind",
                        label: localizer.string(isOpening ? "tradeDetail.fact.openingAuction" : "tradeDetail.fact.closingAuction"),
                        value: auctionWords(auction, decimals: dp),
                        tooltip: localizer.string("tradeDetail.tip.auction")
                    )
                ]
            ))
        }

        let segs = schedule.segments(for: owningTD).filter { $0.kind != .closed }
        var hourRows: [TradeFactRowViewModel] = segs.enumerated().map { idx, seg in
            let isNow = (wallNow >= seg.start && wallNow < seg.end)
            return makeRow(
                id: "hrs:\(idx):\(seg.kind.rawValue)",
                label: phraseBook.sessionName(seg.kind),
                value: phraseBook.sessionSpanET(seg),
                tooltip: localizer.string("tradeDetail.tip.contractDetails"),
                isNow: isNow,
                badgeTag: isNow ? localizer.string("tradeDetail.now") : nil
            )
        }
        if schedule.isHalfDay(owningTD) {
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
        let blockSchedule = (schedule.profile == .usEquities && schedule.hasEarlySession) ? schedule : marketSchedule
        let isWeekendNow = ChartDayBlock.of(wallTime: wallNow, schedule: blockSchedule).isWeekend
        let hoursTitle = (owningTD == liveTradeDate && !isWeekendNow)
            ? localizer.string("tradeDetail.factSection.hoursToday")
            : localizer.format("tradeDetail.factSection.hoursDate", dayNames.translated(owningTD.label))
        sections.append(TradeFactSectionViewModel(id: "hours", title: hoursTitle, rows: hourRows))

        // 4. Listing & Data Feed
        var listingRows: [TradeFactRowViewModel] = []
        if isIndex {
            let proxy = underlying?.proxyETFSymbol ?? "SPY"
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
            listingRows.append(
                makeRow(
                    id: "list:step",
                    label: localizer.string("tradeDetail.fact.priceStep"),
                    value: priceStep
                )
            )
        }
        let primaryExch = resolvedContract?.primaryExchange ?? underlying?.primaryExchange
        listingRows.append(
            makeRow(
                id: "list:exch",
                label: localizer.string("tradeDetail.fact.listingExchange"),
                value: primaryExch.map { isIndex ? $0 : localizer.format("tradeDetail.fact.routedSmart", $0) } ?? KeelFormat.emDash
            )
        )
        let dataValue: String
        let dataTip: String
        if let why = priceReason(for: contract ?? underlying) {
            dataValue = localizer.words(why)
            dataTip = localizer.sentence(why, now: clock.now)
        } else if !replayEngine.isReplaying, quote?.hasPrice != true {
            // Nobody has said yet what will come.
            dataValue = KeelFormat.emDash
            dataTip = localizer.string("price.why.awaited")
        } else if !replayEngine.isReplaying, !connectionState.isConnected {
            dataValue = localizer.string("common.frozen")
            dataTip = localizer.string("common.frozenHelp")
        } else if quote?.feedKind.isDelayed == true || meta?.feedKind.isDelayed == true {
            dataValue = phraseBook.delayed15To20Min
            dataTip = localizer.string("tradeDetail.tip.delayed")
        } else if replayEngine.isReplaying {
            dataValue = localizer.string("tradeDetail.fact.dataHistory")
            dataTip = localizer.string("tradeDetail.tip.replayData")
        } else if !connectionState.isConnected {
            dataValue = localizer.string("common.frozen")
            dataTip = localizer.string("replay.frozenTooltip")
        } else {
            dataValue = localizer.string("replay.live")
            dataTip = localizer.string("tradeDetail.tip.streaming")
        }
        listingRows.append(makeRow(id: "list:data", label: localizer.string("tradeDetail.fact.data"), value: dataValue, tooltip: dataTip))
        sections.append(TradeFactSectionViewModel(id: "listing", title: localizer.string("tradeDetail.factSection.listing"), rows: listingRows))

        let covChoice: TradingHoursChoice = isOption && schedule.hasExtendedSessions ? .extended : isIndex || isOption ? .regular : .always
        let coverageBar = schedule.coverage(for: covChoice, tradeDate: owningTD, now: refTimestamp)

        return TradeFactsViewModel(
            sections: sections,
            tradingHoursCoverageBar: coverageBar,
            bannerNotes: [isFrozen ? frozenNote : nil, facts.error.map { refusalText(for: $0) }].compactMap { $0 }
        )
    }

    private func buildActivity(
        baseSymbol: String,
        contract: Contract?,
        facts: MarketReading<ContractMetadata>,
        fillGroups: [TradeDayFillGroup],
        currentTradeDate: TradeDate
    ) -> TradeActivityViewModel {
        let isOption = (contract?.kind == .option)
        let optionId = isOption ? contract?.id : nil

        struct RawActivityEntry {
            let id: String
            let referenceId: String
            let kind: TradeActivityRowViewModel.Kind
            let tradeDate: TradeDate
            let day: TradeDate
            let minuteET: Int?
            let customTimeLabel: String?
            let kindWord: String
            let summaryText: String
            let sourceLabel: String
            let tooltip: String
            let selectionTarget: WorkspaceSelection

            init(
                id: String,
                referenceId: String,
                kind: TradeActivityRowViewModel.Kind,
                tradeDate: TradeDate,
                day: TradeDate,
                minuteET: Int?,
                customTimeLabel: String? = nil,
                kindWord: String,
                summaryText: String,
                sourceLabel: String,
                tooltip: String,
                selectionTarget: WorkspaceSelection
            ) {
                self.id = id
                self.referenceId = referenceId
                self.kind = kind
                self.tradeDate = tradeDate
                self.day = day
                self.minuteET = minuteET
                self.customTimeLabel = customTimeLabel
                self.kindWord = kindWord
                self.summaryText = summaryText
                self.sourceLabel = sourceLabel
                self.tooltip = tooltip
                self.selectionTarget = selectionTarget
            }
        }

        var entries: [RawActivityEntry] = []
        let schedule = facts.value?.schedule ?? .usEquities
        let blockSchedule = (schedule.profile == .usEquities && schedule.hasEarlySession) ? schedule : marketSchedule
        let dayNames = WorkspaceDayNames(language: localizer.language)
        let engineText = self.engineText
        let refNow = replayEngine.isReplaying ? replayEngine.moment.timestamp : clock.now
        let phrases = TradingPhrases(localizer: localizer, now: refNow)

        func matchesContract(_ candidate: Contract) -> Bool {
            if let optionId {
                return candidate.id == optionId
            }
            return candidate.symbol == baseSymbol
        }

        func weekendTime(of wall: EasternWallTime) -> String? {
            guard ChartDayBlock.of(wallTime: wall, schedule: blockSchedule).isWeekend else { return nil }
            if localizer.clock.isDefault {
                return explained("\(wall.calendarDate.weekday.shortName) \(wall.timeLabel)")
            }
            let local = localizer.clock.wallTime(of: wall.toDate())
            return "\(localizer.shortWeekday(local.date.weekday)) \(localizer.clock.time(minute: local.minuteOfDay))"
        }

        // 1. Working & rejected orders (`IB Gateway`)
        for ord in effectiveOpenOrders where matchesContract(ord.contract) {
            guard !portfolioState.clearedRejectedOrderIds.contains(ord.id) else { continue }
            let word = localizer.string((ord.status == .inactive) ? "portfolio.rejectedState" : "tradeDetail.activity.order")
            let described = OrderDescriber.describe(ord, context: OrderDescriptionContext(now: refNow, comboName: nameOfStrategy(ord)))
            let ordTitle = localizer.language == .english
                ? described.title
                : phrases.title(of: draftForRow(of: ord), quote: equityOrIndexQuote(forSymbol: ord.contract.symbol))
            let ordDetail = (localizer.language == .english && localizer.clock.isDefault) ? described.detail : phrases.detail(of: ord)
            let ordState = phrases.text(described.state)
            entries.append(
                RawActivityEntry(
                    id: "act:order:\(ord.id)",
                    referenceId: ord.id,
                    kind: .order,
                    tradeDate: currentTradeDate,
                    day: currentTradeDate,
                    minuteET: replayEngine.isReplaying ? replayEngine.moment.calendarMinuteET : EasternWallTime(date: clock.now).minuteOfDay,
                    kindWord: word,
                    summaryText: "\(ordTitle) \u{00B7} \(ordDetail) \u{00B7} \(ordState)",
                    sourceLabel: phraseBook.ibGateway,
                    tooltip: localizer.string("tradeDetail.tip.workingOrder"),
                    selectionTarget: .order(id: ord.id)
                )
            )
        }

        // 2. The fills of today (`IB Gateway`)
        for grp in fillGroups {
            for fill in grp.rows where matchesContract(fill.execution.contract) && isKnownYet(fill.execution.timestamp) {
                let exec = fill.execution
                let wall = EasternWallTime(date: exec.timestamp)
                let verb = localizer.string((exec.side == .buy) ? "portfolio.bought" : "portfolio.sold")
                let vName = TradeDetailViewModel.venueDisplayName(exec.venue)
                entries.append(
                    RawActivityEntry(
                        id: "act:fill:\(fill.id)",
                        referenceId: fill.id,
                        kind: .fill,
                        tradeDate: grp.tradeDate,
                        day: wall.calendarDate,
                        minuteET: wall.minuteOfDay,
                        customTimeLabel: weekendTime(of: wall),
                        kindWord: localizer.string("tradeDetail.activity.fill"),
                        summaryText: "\(verb) \(KeelFormat.quantity(exec.quantity)) @ \(KeelFormat.price(exec.price, isOption: exec.contract.kind == .option)) \u{00B7} \(vName)",
                        sourceLabel: phraseBook.ibGateway,
                        tooltip: localizer.clock.isDefault
                            ? localizer.string("portfolio.filledTip")
                            : localizer.format("time.filledTip", localizer.formattedMidnightET(on: currentTradeDate)),
                        selectionTarget: .fill(id: fill.id)
                    )
                )
            }
        }

        // 3. Today's cancelled/expired orders (`IB Gateway`, today-only per `T23`)
        let rejected = rejectedOrdersToday.filter { refused in !effectiveOpenOrders.contains { $0.id == refused.order.id } }
        let ended = effectiveCompletedOrders.filter { $0.outcome == .cancelled || $0.outcome == .expired } + rejected
        for comp in ended where matchesContract(comp.order.contract) {
            let wall = comp.completedAt.map { EasternWallTime(date: $0) }
            let ord = comp.order
            // The same words as those of a working order: IB's code for the type says nothing to a person.
            let title = localizer.language == .english
                ? OrderDescriber.describe(ord, context: OrderDescriptionContext(now: refNow)).title
                : phrases.title(of: OrderTicketViewModel.draft(for: ord), quote: equityOrIndexQuote(forSymbol: ord.contract.symbol))
            // Keel's own sentence, or IBKR's words letter for letter (`A108`).
            let reason = !comp.displayStatusText.isEmpty
                ? TradingPhrases(localizer: localizer, now: clock.now).reason(comp.displayStatusText)
                : localizer.string(comp.outcome == .expired ? "tradeDetail.activity.expired" : "tradeDetail.activity.cancelled")
            entries.append(
                RawActivityEntry(
                    id: "act:cancel:\(ord.id)",
                    referenceId: ord.id,
                    kind: .cancelled,
                    tradeDate: wall.map { schedule.tradeDate(wallTime: $0) } ?? currentTradeDate,
                    day: wall?.calendarDate ?? currentTradeDate,
                    minuteET: wall?.minuteOfDay,
                    customTimeLabel: wall.flatMap(weekendTime(of:)),
                    kindWord: localizer.string(comp.outcome == .rejected ? "portfolio.rejectedState" : "tradeDetail.activity.cancelled"),
                    summaryText: "\(title) \u{00D7} \(KeelFormat.quantity(ord.totalQuantity)) \u{00B7} \(reason)",
                    sourceLabel: phraseBook.ibGateway,
                    tooltip: localizer.clock.isDefault
                        ? localizer.string("portfolio.filledTip")
                        : localizer.format("time.filledTip", localizer.formattedMidnightET(on: currentTradeDate)),
                    selectionTarget: .cancelledOrder(id: ord.id)
                )
            )
        }

        // 4. Alerts on `symbol` (`Keel`)
        for rule in alertEngineState.rules where rule.subject.underlyingSymbol == baseSymbol && isKnownYet(rule.createdAt) {
            if isOption, rule.subject.contract?.id != optionId {
                continue
            }
            let summary = engineText.alertSentence(rule)
            let stateSuffix = rule.isEnabled ? "" : localizer.string("tradeDetail.activity.alertOffSuffix")
            // An alert stands in its trade date's group; at a weekend it sorts by the weekend moment it shows (`A198`).
            let wall = EasternWallTime(date: rule.createdAt)
            let weekendAlertTime = weekendTime(of: wall)
            let setOn = schedule.tradeDate(wallTime: wall)
            entries.append(
                RawActivityEntry(
                    id: "act:alert:\(rule.id)",
                    referenceId: rule.id,
                    kind: .alert,
                    tradeDate: setOn,
                    day: weekendAlertTime != nil ? wall.calendarDate : setOn,
                    minuteET: weekendAlertTime != nil ? wall.minuteOfDay : nil,
                    customTimeLabel: weekendAlertTime,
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
            guard item.symbol == baseSymbol, item.kind != .connection, isKnownYet(item.timestamp) else { continue }
            let wall = EasternWallTime(date: item.timestamp)
            entries.append(
                RawActivityEntry(
                    id: "act:notif:\(item.id)",
                    referenceId: item.id,
                    kind: .notification,
                    tradeDate: schedule.tradeDate(wallTime: wall),
                    day: wall.calendarDate,
                    minuteET: wall.minuteOfDay,
                    customTimeLabel: weekendTime(of: wall),
                    kindWord: localizer.string("tradeDetail.activity.notice"),
                    summaryText: engineText.title(of: item),
                    sourceLabel: "Keel",
                    tooltip: localizer.string("tradeDetail.tip.keelNotification"),
                    selectionTarget: .notification(id: item.id)
                )
            )
        }

        entries.sort { lhs, rhs in
            if lhs.day != rhs.day { return lhs.day > rhs.day }
            let lMinute = lhs.minuteET ?? 0
            let rMinute = rhs.minuteET ?? 0
            if lMinute != rMinute { return lMinute > rMinute }
            return lhs.id < rhs.id
        }

        var groups: [TradeActivityDayGroupViewModel] = []
        for entry in entries {
            let tradeDay = replayDayIndex(of: entry.tradeDate)
            let canReplay = (entry.minuteET != nil && entry.kind != .order && entry.kind != .alert)
            let timeStr: String
            if let custom = entry.customTimeLabel {
                timeStr = custom
            } else if let minute = entry.minuteET {
                timeStr = localizer.clock.isDefault
                    ? KeelFormat.timeOfDay(minute: minute)
                    : localizer.formattedTime(easternCalendarDate: entry.day, minuteET: minute, relativeTo: entry.tradeDate)
            } else {
                timeStr = dayNames.translated(entry.day.shortLabel)
            }
            let rowVM = TradeActivityRowViewModel(
                id: entry.id,
                referenceId: entry.referenceId,
                kind: entry.kind,
                timeLabel: timeStr,
                kindWord: entry.kindWord,
                summaryText: entry.summaryText,
                sourceLabel: entry.sourceLabel,
                tooltip: entry.tooltip,
                dayOffset: replayDayIndex(of: entry.day),
                minuteET: entry.minuteET,
                canReplayMoment: canReplay,
                selectionTarget: entry.selectionTarget,
                isSelected: selection == entry.selectionTarget
            )
            if let lastIdx = groups.indices.last, groups[lastIdx].tradeDayOffset == tradeDay {
                let old = groups[lastIdx]
                groups[lastIdx] = TradeActivityDayGroupViewModel(
                    id: old.id,
                    tradeDayOffset: old.tradeDayOffset,
                    title: old.title,
                    rows: old.rows + [rowVM]
                )
            } else {
                let head: String
                if let weekendHead = dayNames.weekendDayHeading(
                    for: entry.tradeDate,
                    at: refNow,
                    schedule: blockSchedule,
                    referenceYear: currentTradeDate.year
                ) {
                    head = weekendHead
                } else {
                    let di = dayNames.translated(entry.tradeDate.label)
                    let todaySuffix = entry.tradeDate == liveTradeDate
                        ? " \u{00B7} \(localizer.string("portfolio.range.today").lowercased())"
                        : ""
                    head = di + todaySuffix
                }
                groups.append(
                    TradeActivityDayGroupViewModel(
                        id: "td:\(tradeDay)",
                        tradeDayOffset: tradeDay,
                        title: head,
                        rows: [rowVM]
                    )
                )
            }
        }

        let isTradable = (contract?.kind != .index) && (contract?.isTradable ?? true)
        let gate = currentTradeGate(forSymbol: baseSymbol)
        let emptyMsg: String? = groups.isEmpty
            ? noActivityOfPastDay ?? localizer.format("tradeDetail.activity.empty", "\(baseSymbol)")
            : nil
        let emptyActionTitle: String?
        let emptyActionSym: String?
        if groups.isEmpty {
            if isTradable {
                emptyActionTitle = localizer.string("command.newOrder")
                emptyActionSym = baseSymbol
            } else {
                let proxy = contract?.proxyETFSymbol ?? "SPY"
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

// MARK: - A04: details pane without waiting

extension KeelStore {
    /// The details pane for the symbol on show, built at once from what the store holds.
    public func tradeDetailViewModelImmediate(box: ChartBox) -> TradeDetailViewModel {
        let symbol = navigation.activeSymbol
        return buildTradeDetailViewModel(
            baseSymbol: symbol,
            contract: brokerContract(forSymbol: symbol),
            box: box,
            fillGroups: shownFillGroups,
            currentTradeDate: currentReferenceTradeDate(),
            onlyActiveTab: true
        )
    }

    /// An article open for reading is the store's transient tool, so Escape closes it first.
    public static let newsReaderToolId = "detail.reader"

    /// Marks a headline as the selected one without opening it (the arrow keys and the right-click menu).
    public func selectNewsHeadline(id: String?) {
        let act = LoggedAct(log, "select-news-headline", ["id": id]); defer { act.end() }
        guard tradeDetailState.selectedHeadlineId != id else { act.no("tradeDetailState.selectedHeadlineId != id"); return }
        tradeDetailState.selectedHeadlineId = id
        notifyT16StateChanged()
    }
}
