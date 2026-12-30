import Foundation
import KeelDomain
import Synchronization

// MARK: - Shared Bounded News Article Cache & Timeout Gate (`A239`)

/// Cache key identifying a single news article body across both Trade and Peek (`A239` P3).
public struct NewsArticleCacheKey: Sendable, Hashable, Codable {
    public let providerCode: String
    public let articleId: String

    public init(providerCode: String, articleId: String) {
        self.providerCode = providerCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        self.articleId = articleId.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Bounded least-recently-used in-memory store of loaded news article texts shared between Trade and Peek (`A239` P3).
public struct BoundedNewsArticleCache: Sendable {
    public static let defaultCapacity = 128

    public var capacity: Int {
        didSet {
            capacity = max(1, capacity)
            evictIfNeeded()
        }
    }

    private var entries: [NewsArticleCacheKey: NewsArticleBody] = [:]
    private var lruOrder: [NewsArticleCacheKey] = []

    public init(capacity: Int = BoundedNewsArticleCache.defaultCapacity) {
        self.capacity = max(1, capacity)
    }

    public var count: Int { entries.count }

    public mutating func value(for key: NewsArticleCacheKey) -> NewsArticleBody? {
        guard let hit = entries[key] else { return nil }
        touch(key)
        return hit
    }

    public mutating func store(_ body: NewsArticleBody, for key: NewsArticleCacheKey) {
        entries[key] = body
        touch(key)
        evictIfNeeded()
    }

    public mutating func removeAll() {
        entries.removeAll()
        lruOrder.removeAll()
    }

    private mutating func touch(_ key: NewsArticleCacheKey) {
        if let idx = lruOrder.firstIndex(of: key) {
            lruOrder.remove(at: idx)
        }
        lruOrder.append(key)
    }

    private mutating func evictIfNeeded() {
        while entries.count > capacity, !lruOrder.isEmpty {
            let oldest = lruOrder.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }
}

/// Single-shot thread-safe rendezvous allowing a timed-out or cancelled wait to return immediately
/// even if an underlying broker call never answers (`A239` P3).
private final class NewsArticleSingleResumeGate<Value: Sendable>: Sendable {
    private struct State: Sendable {
        var resolved: Value?
        var waiter: CheckedContinuation<Value, Never>?
    }

    private let state = Mutex(State())

    func resolve(_ value: Value) {
        let waiter: CheckedContinuation<Value, Never>? = state.withLock { s in
            guard s.resolved == nil else { return nil }
            s.resolved = value
            let cont = s.waiter
            s.waiter = nil
            return cont
        }
        waiter?.resume(returning: value)
    }

    func wait() async -> Value {
        await withCheckedContinuation { continuation in
            let immediate: Value? = state.withLock { s in
                if let resolved = s.resolved {
                    return resolved
                }
                s.waiter = continuation
                return nil
            }
            if let immediate {
                continuation.resume(returning: immediate)
            }
        }
    }
}

// MARK: - Peek Open News Article State (`PANEL.md` §4, `A239`)

/// The headline currently open for reading inside Peek's `News` tab (`A239`).
public struct PeekOpenNewsArticleState: Sendable, Hashable, Codable {
    public enum Phase: Sendable, Hashable, Codable {
        case loading
        case loaded(NewsArticleBody)
        case notice(String)
    }

    /// The exact previewed row this article belongs to (`PANEL.md` §4).
    public let target: PeekResolvedTarget
    /// Headline snapshot displayed immediately while the body loads (`A239` P3).
    public let headline: NewsHeadline
    /// Current loading phase of the article body.
    public var phase: Phase

    public init(target: PeekResolvedTarget, headline: NewsHeadline, phase: Phase) {
        self.target = target
        self.headline = headline
        self.phase = phase
    }
}

/// Result of one shared news-article fetch (`A239` P2–P5).
internal enum NewsArticleLoadResult: Sendable {
    case loaded(NewsArticleBody)
    case noText(sentence: String)
}

// MARK: - Shared News Article Loader & Peek Reader Operations on `KeelStore` (`A239`)

extension KeelStore {
    /// Bounded wait for a single `broker.newsArticle` call before ending with a sentence (`A239` P3).
    public static let defaultNewsArticleTimeoutSeconds: TimeInterval = 15.0

    /// Number of loaded article texts currently held in the shared bounded cache (`A239` P3).
    public var cachedNewsArticleCount: Int { newsArticleCache.count }

    /// Configures the shared bounded cache capacity (primarily for deterministic tests).
    internal func setNewsArticleCacheCapacity(_ capacity: Int) {
        newsArticleCache.capacity = capacity
    }

    /// Shared refusal wording for an article that came without text (`A239` P2 & P4).
    ///
    /// Keeps Trade's sentences for not connected, servers away, PDF, silence/timeout, and general Gateway errors;
    /// uses `"IBKR gives only the headline of this article."` when the Gateway refuses because the provider is not
    /// subscribed or gives no text.
    public func newsArticleRefusalText(for error: any Error) -> String {
        if let brokerError = error as? BrokerError {
            switch brokerError {
            case .notConnected, .articleIsPDF:
                return refusalText(for: brokerError)
            case .articleNotFound:
                return localizer.string("tradeDetail.refused.headlineOnly")
            case .gatewayError(let code, let message):
                if MarketHub.saysNoConnection(brokerError) {
                    return refusalText(for: BrokerError.notConnected)
                }
                if MarketHub.isSilence(brokerError) || MarketHub.isTakenElsewhere(brokerError) {
                    return refusalText(for: brokerError)
                }
                if code == 10_276
                    || code == 354
                    || code == 10_089
                    || code == 10_090
                    || Self.isUnsubscribedOrNoArticleTextMessage(message) {
                    return localizer.string("tradeDetail.refused.headlineOnly")
                }
                return refusalText(for: brokerError)
            default:
                return refusalText(for: brokerError)
            }
        }
        return refusalText(for: error)
    }

    private static func isUnsubscribedOrNoArticleTextMessage(_ message: String) -> Bool {
        let lower = message.lowercased()
        let markers = [
            "not subscribed",
            "no news subscription",
            "no data available",
            "no article",
            "headline only",
            "news feed is not allowed",
            "not allowed for news",
            "no market data permissions"
        ]
        return markers.contains { lower.contains($0) }
    }

    /// Fills what the answer left out from the headline and drops empty paragraphs (`A239`).
    /// The broker hands over plain text (`NewsArticleText`). It is not stripped a second time here:
    /// a decoded `<MSFT US>` would be taken for a tag then and be lost.
    internal static func filledArticleBody(
        _ raw: NewsArticleBody,
        fallbackHeadline headline: NewsHeadline?
    ) -> NewsArticleBody {
        let cleanParagraphs = raw.paragraphs.filter { !$0.allSatisfy(\.isWhitespace) }
        let rawTitle = raw.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenHeadline = rawTitle.isEmpty ? (headline?.headline ?? "") : raw.headline
        let chosenProviderName = raw.providerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (headline?.providerName ?? raw.providerCode)
            : raw.providerName
        let chosenSymbols = raw.relatedSymbols.isEmpty ? (headline?.relatedSymbols ?? []) : raw.relatedSymbols
        return NewsArticleBody(
            id: raw.id,
            articleId: raw.articleId,
            providerCode: raw.providerCode.isEmpty ? (headline?.providerCode ?? "") : raw.providerCode,
            providerName: chosenProviderName,
            timestamp: raw.timestamp,
            tradeDate: raw.tradeDate,
            dayOffset: raw.dayOffset,
            minuteET: raw.minuteET,
            timeLabel: raw.timeLabel,
            headline: chosenHeadline,
            relatedSymbols: chosenSymbols,
            paragraphs: cleanParagraphs
        )
    }

    /// One shared loader for both Trade and Peek (`A239` P2–P5):
    /// checks the shared bounded cache, calls `broker.newsArticle` with a bounded timeout on `clock`,
    /// caches loaded text, and maps refusals or empty text to one sentence.
    internal func loadNewsArticle(
        headline: NewsHeadline?,
        providerCode: String,
        articleId: String
    ) async -> NewsArticleLoadResult {
        let key = NewsArticleCacheKey(providerCode: providerCode, articleId: articleId)
        if let cached = newsArticleCache.value(for: key) {
            return .loaded(Self.filledArticleBody(cached, fallbackHeadline: headline))
        }

        let result = await fetchNewsArticleWithTimeout(
            providerCode: providerCode,
            articleId: articleId,
            timeoutSeconds: newsArticleTimeoutSeconds
        )

        switch result {
        case .success(let body):
            let filled = Self.filledArticleBody(body, fallbackHeadline: headline)
            guard !filled.paragraphs.isEmpty else {
                return .noText(sentence: localizer.string("tradeDetail.refused.headlineOnly"))
            }
            newsArticleCache.store(filled, for: key)
            return .loaded(filled)

        case .failure(let error):
            return .noText(sentence: newsArticleRefusalText(for: error))
        }
    }

    private func fetchNewsArticleWithTimeout(
        providerCode: String,
        articleId: String,
        timeoutSeconds: TimeInterval
    ) async -> Result<NewsArticleBody, any Error> {
        let broker = self.broker
        let clock = self.clock
        let deadline = clock.now.addingTimeInterval(timeoutSeconds)
        let gate = NewsArticleSingleResumeGate<Result<NewsArticleBody, any Error>>()

        let fetchTask = Task {
            do {
                let body = try await broker.newsArticle(providerCode: providerCode, articleId: articleId)
                gate.resolve(.success(body))
            } catch {
                gate.resolve(.failure(error))
            }
        }

        let timeoutTask = Task {
            do {
                try await clock.sleep(until: deadline)
                fetchTask.cancel()
                gate.resolve(.failure(BrokerError.noAnswerInTime))
            } catch {
                // Cancelled once the fetch finished or the caller moved on.
            }
        }

        return await withTaskCancellationHandler {
            let outcome = await gate.wait()
            timeoutTask.cancel()
            if case .failure(let error) = outcome, (error as? BrokerError) == .noAnswerInTime {
                fetchTask.cancel()
            }
            return outcome
        } onCancel: {
            fetchTask.cancel()
            timeoutTask.cancel()
            gate.resolve(.failure(CancellationError()))
        }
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

    internal func makePeekNewsArticleReaderViewModel(
        from open: PeekOpenNewsArticleState
    ) -> TradeNewsArticleReaderViewModel {
        switch open.phase {
        case .loading:
            return makeNewsArticleReaderViewModel(
                id: open.headline.id,
                providerCode: open.headline.providerCode,
                providerName: open.headline.providerName,
                timestamp: open.headline.timestamp,
                timeLabel: open.headline.timeLabel,
                headline: open.headline.headline,
                relatedSymbols: open.headline.relatedSymbols,
                paragraphs: [localizer.string("tradeDetail.news.loadingArticle")],
                isLoading: true,
                isNoticeParagraph: true
            )
        case .loaded(let body):
            return makeNewsArticleReaderViewModel(
                id: open.headline.id,
                // The line under the title is that of the headline clicked: an answer has no time of its own.
                providerCode: open.headline.providerCode,
                providerName: open.headline.providerName,
                timestamp: open.headline.timestamp,
                timeLabel: open.headline.timeLabel,
                headline: open.headline.headline,
                relatedSymbols: open.headline.relatedSymbols,
                paragraphs: body.paragraphs,
                isLoading: false,
                isNoticeParagraph: false
            )
        case .notice(let sentence):
            return makeNewsArticleReaderViewModel(
                id: open.headline.id,
                providerCode: open.headline.providerCode,
                providerName: open.headline.providerName,
                timestamp: open.headline.timestamp,
                timeLabel: open.headline.timeLabel,
                headline: open.headline.headline,
                relatedSymbols: open.headline.relatedSymbols,
                paragraphs: [sentence],
                isLoading: false,
                isNoticeParagraph: true
            )
        }
    }

    // MARK: - Peek News Headlines & Article Lifecycle (`PANEL.md` §4, `A239`)

    /// Headlines currently shown in Peek's `News` tab for `rawSymbol`, matching `PeekStageBuilder.buildNewsTab` ordering.
    internal func peekNewsHeadlines(forSymbol rawSymbol: String) -> [NewsHeadline] {
        let norm = PeekBuildContext.normalized(rawSymbol)
        if equityOrIndexContract(forSymbol: norm)?.kind == .index {
            return []
        }
        let ownList = market.headlines(norm).value ?? []
        let sourceList = ownList.isEmpty ? (market.headlines(nil).value ?? []) : ownList
        let ordered = sourceList.sorted { $0.timestamp > $1.timestamp }
        return Array(ordered.prefix(PeekStageBuilder.newsLimit))
    }

    /// Current resolved Peek target without building the full panel view model.
    internal func currentPeekResolvedTarget() -> PeekResolvedTarget {
        resolvePeekTarget(
            positions: effectivePositions,
            openOrders: effectiveOpenOrders,
            completedOrders: effectiveCompletedOrders,
            executions: resolvedAllExecutionsForPeek()
        )
    }

    /// The open article belonging to the currently previewed row on Peek's `News` tab, or `nil`.
    public var activePeekNewsArticle: PeekOpenNewsArticleState? {
        guard overlays.isPeekOpen,
              !isLocked,
              peekState.preferredTab == .news,
              let open = peekState.openNewsArticle else {
            return nil
        }
        let currentTarget = currentPeekResolvedTarget()
        guard open.target == currentTarget,
              currentTarget.supportsNewsTab else {
            return nil
        }
        return open
    }

    /// True while a news article text is open inside Peek's `News` tab for the currently previewed row.
    public var isPeekNewsArticleOpen: Bool {
        activePeekNewsArticle != nil
    }

    /// Immediately displays the headline and metadata line in Peek, marks it read in the shared read set,
    /// and starts loading its text (or shows cached text immediately without another broker call) (`A239` P2–P3).
    @discardableResult
    public func startOpeningPeekNewsArticle(id rawId: String) -> Task<Void, Never>? {
        let act = LoggedAct(log, "open-peek-news-article", ["articleId": rawId]); defer { act.end() }
        let trimmed = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard overlays.isPeekOpen,
              !isLocked,
              !trimmed.isEmpty else {
            _ = act.no("peek closed, locked, or empty id")
            return nil
        }
        let target = currentPeekResolvedTarget()
        guard target.supportsNewsTab, let symbol = target.primarySymbol else {
            _ = act.no("target has no news tab")
            return nil
        }
        guard let matchedHeadline = peekNewsHeadlines(forSymbol: symbol).first(where: {
            $0.id == trimmed || $0.articleId == trimmed
        }) else {
            _ = act.no("headline not in peek news list")
            return nil
        }

        // Cancel any former in-flight Peek article load so its answer can never overwrite this one.
        peekArticleLoadTask?.cancel()
        peekArticleLoadTask = nil
        peekArticleLoadToken &+= 1
        let myToken = peekArticleLoadToken

        // Shared read set with Trade; does NOT alter Trade's active tab or open article (`A239` P2).
        tradeDetailState.readArticleIds.insert(matchedHeadline.id)
        tradeDetailState.readArticleIds.insert(matchedHeadline.articleId)
        clearPeekMoreMenuFlag()

        let cacheKey = NewsArticleCacheKey(
            providerCode: matchedHeadline.providerCode,
            articleId: matchedHeadline.articleId
        )
        if let cached = newsArticleCache.value(for: cacheKey) {
            let body = Self.filledArticleBody(cached, fallbackHeadline: matchedHeadline)
            tradeDetailState.readArticleIds.insert(body.id)
            tradeDetailState.readArticleIds.insert(body.articleId)
            peekState.preferredTab = .news
            peekState.openNewsArticle = PeekOpenNewsArticleState(
                target: target,
                headline: matchedHeadline,
                phase: .loaded(body)
            )
            bumpVersion()
            return nil
        }

        // Show headline and metadata immediately while loading (`A239` P3).
        peekState.preferredTab = .news
        peekState.openNewsArticle = PeekOpenNewsArticleState(
            target: target,
            headline: matchedHeadline,
            phase: .loading
        )
        bumpVersion()

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.loadNewsArticle(
                headline: matchedHeadline,
                providerCode: matchedHeadline.providerCode,
                articleId: matchedHeadline.articleId
            )
            guard !Task.isCancelled,
                  self.peekArticleLoadToken == myToken,
                  self.overlays.isPeekOpen,
                  !self.isLocked,
                  self.peekState.preferredTab == .news,
                  let currentOpen = self.peekState.openNewsArticle,
                  currentOpen.target == target,
                  currentOpen.headline.id == matchedHeadline.id,
                  self.currentPeekResolvedTarget() == target else {
                return
            }
            self.peekArticleLoadTask = nil
            switch outcome {
            case .loaded(let body):
                self.tradeDetailState.readArticleIds.insert(body.id)
                self.tradeDetailState.readArticleIds.insert(body.articleId)
                self.peekState.openNewsArticle = PeekOpenNewsArticleState(
                    target: target,
                    headline: matchedHeadline,
                    phase: .loaded(body)
                )
            case .noText(let sentence):
                self.peekState.openNewsArticle = PeekOpenNewsArticleState(
                    target: target,
                    headline: matchedHeadline,
                    phase: .notice(sentence)
                )
            }
            self.bumpVersion()
        }
        peekArticleLoadTask = task
        return task
    }

    /// Opens a headline inside Peek's `News` tab and awaits completion of its load (`A239`).
    @discardableResult
    public func openPeekNewsArticle(id rawId: String) async -> Bool {
        let trimmed = rawId.trimmingCharacters(in: .whitespacesAndNewlines)
        let beforeToken = peekArticleLoadToken
        let task = startOpeningPeekNewsArticle(id: trimmed)
        let didStart = (peekArticleLoadToken != beforeToken)
        if let task {
            await task.value
        }
        return didStart
    }

    /// Returns from an open Peek news article to the headline list (`PANEL.md` §4, `A239`).
    @discardableResult
    public func closePeekNewsArticle() -> Bool {
        let act = LoggedAct(log, "close-peek-news-article"); defer { act.end() }
        let hadOpen = peekState.openNewsArticle != nil
        cancelAndClearPeekNewsArticle()
        if hadOpen {
            clearPeekMoreMenuFlag()
            bumpVersion()
            return true
        }
        return act.no("no open peek news article")
    }

    /// Steps to the previous (`delta < 0`) or next (`delta > 0`) headline in Peek while an article is open (`PANEL.md` §4, `A239`).
    /// Does nothing at the ends while still consuming the key so rows behind Peek do not move.
    @discardableResult
    public func stepPeekNewsArticle(delta: Int) -> Bool {
        guard delta != 0, let open = activePeekNewsArticle else { return false }
        guard let sym = open.target.primarySymbol else { return true }
        let list = peekNewsHeadlines(forSymbol: sym)
        guard let idx = list.firstIndex(where: {
            $0.id == open.headline.id || $0.articleId == open.headline.articleId
        }) else {
            return true
        }
        let nextIdx = idx + (delta < 0 ? -1 : 1)
        guard list.indices.contains(nextIdx) else {
            return true
        }
        _ = startOpeningPeekNewsArticle(id: list[nextIdx].id)
        return true
    }

    /// Cancels any in-flight Peek article load and clears `peekState.openNewsArticle` without bumping version.
    internal func cancelAndClearPeekNewsArticle() {
        if peekArticleLoadTask != nil || peekState.openNewsArticle != nil {
            peekArticleLoadTask?.cancel()
            peekArticleLoadTask = nil
            peekArticleLoadToken &+= 1
            peekState.openNewsArticle = nil
        }
    }

    /// Clears `peekState.openNewsArticle` only when the resolved Peek target has changed to a different row.
    /// Moving the same row to another table index preserves the open article (`A239`).
    internal func clearPeekNewsArticleIfTargetChanged() {
        guard let open = peekState.openNewsArticle else { return }
        if currentPeekResolvedTarget() != open.target {
            cancelAndClearPeekNewsArticle()
        }
    }
}

extension PeekResolvedTarget {
    /// True for preview kinds that carry the `News` tab (Kind 1 stock position and Kind 3 stock symbol).
    public var supportsNewsTab: Bool {
        switch self {
        case .stockPosition, .symbol:
            return true
        default:
            return false
        }
    }
}
