import Foundation
import Testing
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelSimulate
@testable import KeelCore
import KeelTestSupport

/// Controllable broker wrapping `SimulatedBroker` so tests can delay, reorder, fail, or silence
/// `newsArticle(providerCode:articleId:)` while keeping deterministic simulated market data (`A239`).
private actor ScriptedNewsBroker: KeelBroker {
    enum ArticleBehavior: Sendable {
        case delegate
        case body(NewsArticleBody)
        case error(BrokerError)
        case silent
        case manual
    }

    struct RecordedCall: Sendable, Equatable {
        let providerCode: String
        let articleId: String
    }

    let base: SimulatedBroker
    private var defaultBehavior: ArticleBehavior = .delegate
    private var behaviorsByArticleId: [String: ArticleBehavior] = [:]
    private var recordedCalls: [RecordedCall] = []
    private var pendingByArticleId: [String: [CheckedContinuation<NewsArticleBody, any Error>]] = [:]
    private var silentContinuations: [CheckedContinuation<NewsArticleBody, any Error>] = []
    private var waitersForCall: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var extraEventContinuations: [UUID: AsyncStream<BrokerEvent>.Continuation] = [:]
    private var forcedServersAway = false

    init(clock: any KeelClock) {
        self.base = SimulatedBroker(clock: clock)
    }

    func setServersAway(_ away: Bool) {
        forcedServersAway = away
        let snap = GatewayInfoSnapshot(accountId: CanonicalMarket.accountId, problem: away ? .serversAway : nil)
        for cont in extraEventContinuations.values {
            cont.yield(.gatewayInfoUpdated(snap))
            if away {
                cont.yield(.connectionChanged(.reconnecting(lostAt: TestClock.canonicalNow, attempt: 1)))
            }
        }
    }

    func releaseSilent() {
        let held = silentContinuations
        silentContinuations.removeAll()
        for cont in held {
            cont.resume(throwing: CancellationError())
        }
    }

    func setDefaultBehavior(_ behavior: ArticleBehavior) {
        defaultBehavior = behavior
    }

    func setBehavior(_ behavior: ArticleBehavior, forArticleId articleId: String) {
        behaviorsByArticleId[articleId] = behavior
    }

    func callCount(forArticleId articleId: String? = nil) -> Int {
        guard let articleId else { return recordedCalls.count }
        return recordedCalls.filter { $0.articleId == articleId }.count
    }

    func calls() -> [RecordedCall] { recordedCalls }

    func resetCalls() { recordedCalls.removeAll() }

    func waitForArticleCall(_ articleId: String) async {
        if recordedCalls.contains(where: { $0.articleId == articleId }) { return }
        await withCheckedContinuation { cont in
            waitersForCall[articleId, default: []].append(cont)
        }
    }

    func resumeManual(articleId: String, with result: Result<NewsArticleBody, any Error>) {
        guard var list = pendingByArticleId[articleId], !list.isEmpty else { return }
        let first = list.removeFirst()
        pendingByArticleId[articleId] = list
        first.resume(with: result)
    }

    // MARK: - KeelBroker Forwarding

    func connect() async throws { try await base.connect() }
    func disconnect() async { await base.disconnect() }
    nonisolated func events() -> AsyncStream<BrokerEvent> {
        let baseStream = base.events()
        return AsyncStream { continuation in
            let id = UUID()
            let forwardTask = Task {
                await self.registerEventContinuation(id: id, continuation: continuation)
                for await event in baseStream {
                    continuation.yield(event)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in
                forwardTask.cancel()
                Task { await self.unregisterEventContinuation(id: id) }
            }
        }
    }
    private func registerEventContinuation(id: UUID, continuation: AsyncStream<BrokerEvent>.Continuation) {
        extraEventContinuations[id] = continuation
    }
    private func unregisterEventContinuation(id: UUID) {
        extraEventContinuations.removeValue(forKey: id)
    }
    func connectionState() async -> BrokerConnectionState {
        if forcedServersAway {
            return .reconnecting(lostAt: TestClock.canonicalNow, attempt: 1)
        }
        return await base.connectionState()
    }
    func hasOpenSession() async -> Bool { await base.hasOpenSession() }
    func gatewayInfo() async -> GatewayInfoSnapshot {
        let info = await base.gatewayInfo()
        guard forcedServersAway else { return info }
        return GatewayInfoSnapshot(accountId: info.accountId, problem: .serversAway)
    }
    func accounts() async -> [BrokerAccount] { await base.accounts() }
    func showAccount(_ number: AccountNumber) async throws { try await base.showAccount(number) }
    func accountFigures(of account: AccountNumber) async -> AccountFigures? { await base.accountFigures(of: account) }
    func positions(of account: AccountNumber) async -> [Position] { await base.positions(of: account) }
    func openOrders(of account: AccountNumber) async -> [Order] { await base.openOrders(of: account) }
    func unshownOpenOrders(of account: AccountNumber) async -> [UnshownOrder] { await base.unshownOpenOrders(of: account) }
    func completedOrders(of account: AccountNumber) async -> [CompletedOrder] { await base.completedOrders(of: account) }
    func executions(of account: AccountNumber) async -> [OrderExecution] { await base.executions(of: account) }
    func quoteAtFill(contract: Contract, at: Date) async -> BidAskSnapshot? { await base.quoteAtFill(contract: contract, at: at) }
    func subscribeQuotes(_ contracts: [Contract]) async { await base.subscribeQuotes(contracts) }
    func unsubscribeQuotes(_ contracts: [Contract]) async { await base.unsubscribeQuotes(contracts) }
    func subscribeDepth(_ contract: Contract, rows: Int) async { await base.subscribeDepth(contract, rows: rows) }
    func unsubscribeDepth(_ contract: Contract) async { await base.unsubscribeDepth(contract) }
    func subscribeTimeAndSales(_ contract: Contract) async { await base.subscribeTimeAndSales(contract) }
    func unsubscribeTimeAndSales(_ contract: Contract) async { await base.unsubscribeTimeAndSales(contract) }
    func bars(contract: Contract, interval: BarInterval, query: BarQuery, extendedHours: Bool, keepUpToDate: Bool) async throws -> [Bar] {
        try await base.bars(contract: contract, interval: interval, query: query, extendedHours: extendedHours, keepUpToDate: keepUpToDate)
    }
    func stopLiveBars(contract: Contract, interval: BarInterval, extendedHours: Bool) async {
        await base.stopLiveBars(contract: contract, interval: interval, extendedHours: extendedHours)
    }
    func aroundTheClockHours(for contract: Contract) async throws -> AroundTheClockHours {
        try await base.aroundTheClockHours(for: contract)
    }
    func tradingSchedule(for contract: Contract, lastDays: Int) async throws -> [HistoricalDaySchedule] {
        try await base.tradingSchedule(for: contract, lastDays: lastDays)
    }
    func volatilityHistory(for contract: Contract, kind: VolatilityKind, lastDays: Int) async throws -> [VolatilityPoint] {
        try await base.volatilityHistory(for: contract, kind: kind, lastDays: lastDays)
    }
    func volumeProfile(contract: Contract, regularHoursOnly: Bool) async throws -> [VolumePriceBucket] {
        try await base.volumeProfile(contract: contract, regularHoursOnly: regularHoursOnly)
    }
    func optionExpirations(underlying: String) async throws -> [OptionExpirationSpec] {
        try await base.optionExpirations(underlying: underlying)
    }
    func optionChain(underlying: String, expiryId: String) async throws -> OptionChainSnapshot {
        try await base.optionChain(underlying: underlying, expiryId: expiryId)
    }
    func calculateOptionModel(contract: Contract, optionPrice: Double?, impliedVol: Double?, spot: Double) async throws -> OptionModelQuote {
        try await base.calculateOptionModel(contract: contract, optionPrice: optionPrice, impliedVol: impliedVol, spot: spot)
    }
    func newsProviders() async -> [NewsProvider] { await base.newsProviders() }
    func headlines(symbol: String?, limit: Int) async throws -> [NewsHeadline] {
        try await base.headlines(symbol: symbol, limit: limit)
    }
    func bulletins() async -> [ExchangeBulletin] { await base.bulletins() }
    func scannerDescriptors() async -> [ScannerDescriptor] { await base.scannerDescriptors() }
    func runScanner(code: String, limit: Int) async throws -> [ScannerRow] { try await base.runScanner(code: code, limit: limit) }
    func searchSymbols(query: String) async throws -> [SymbolSearchMatch] { try await base.searchSymbols(query: query) }
    func contractMetadata(for contract: Contract) async throws -> ContractMetadata { try await base.contractMetadata(for: contract) }
    func previewOrder(_ request: BrokerOrderRequest) async throws -> OrderWhatIfPreview { try await base.previewOrder(request) }
    func placeOrder(_ request: BrokerOrderRequest) async throws -> Order { try await base.placeOrder(request) }
    func modifyOrder(id: String, patch: BrokerOrderPatch, in account: AccountNumber) async throws -> Order {
        try await base.modifyOrder(id: id, patch: patch, in: account)
    }
    func cancelOrder(id: String, in account: AccountNumber) async throws { try await base.cancelOrder(id: id, in: account) }
    func cancelAllOrders(in account: AccountNumber) async throws { try await base.cancelAllOrders(in: account) }
    func exerciseOption(_ request: OptionExerciseRequest) async throws { try await base.exerciseOption(request) }

    func newsArticle(providerCode: String, articleId: String) async throws -> NewsArticleBody {
        recordedCalls.append(RecordedCall(providerCode: providerCode, articleId: articleId))
        if let waiters = waitersForCall.removeValue(forKey: articleId) {
            for w in waiters { w.resume() }
        }
        let behavior = behaviorsByArticleId[articleId] ?? defaultBehavior
        switch behavior {
        case .delegate:
            return try await base.newsArticle(providerCode: providerCode, articleId: articleId)
        case .body(let body):
            return body
        case .error(let err):
            throw err
        case .silent:
            // Never resumes on its own and intentionally ignores task cancellation to prove Keel's bounded timeout never hangs.
            return try await withCheckedThrowingContinuation { cont in
                silentContinuations.append(cont)
            }
        case .manual:
            return try await withCheckedThrowingContinuation { cont in
                pendingByArticleId[articleId, default: []].append(cont)
            }
        }
    }
}

@Suite("KeelCore A239 — Headline opens in Peek, shared loader, cache, timeout, HTML sanitizer")
@MainActor
struct PeekNewsArticleA239Tests {

    private func makeFixture(
        language: AppLanguageChoice = .english
    ) async throws -> (store: KeelStore, broker: ScriptedNewsBroker, clock: TestClock, root: URL) {
        let clock = TestClock()
        let broker = ScriptedNewsBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(
            clock: clock,
            broker: broker,
            initialSettings: KeelSettings(language: language)
        )
        try await store.start()
        return (store, broker, clock, root)
    }

    private func openPeekNews(
        store: KeelStore,
        selection: WorkspaceSelection
    ) async -> PeekPanelViewModel {
        store.setSelection(selection)
        store.openPeek()
        store.selectPeekTab(.news)
        await store.settlePeek()
        return store.peekPanelViewModel()
    }

    private func makeCustomBody(
        id: String,
        providerCode: String = "DJNL",
        providerName: String = "Dow Jones",
        headline: String,
        symbols: [String] = ["NVDA"],
        paragraphs: [String]
    ) -> NewsArticleBody {
        NewsArticleBody(
            id: id,
            articleId: id,
            providerCode: providerCode,
            providerName: providerName,
            timestamp: TestClock.canonicalNow,
            dayOffset: 0,
            minuteET: 775,
            timeLabel: "12:55 PM",
            headline: headline,
            relatedSymbols: symbols,
            paragraphs: paragraphs
        )
    }

    @Test("A text is stripped once: a name in angle brackets stays, and the line under the title is that of the headline")
    func aNameInAngleBracketsStaysAndTheTimeIsThatOfTheHeadline() async throws {
        let (store, broker, _, root) = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        defer { Task { await store.shutdown() } }
        let list = await openPeekNews(store: store, selection: .position(id: "NVDA"))
        let first = try #require(list.newsItems.first)
        let text = NewsArticleText.plainParagraphs(from: "<p>Shares of Microsoft &lt;MSFT US&gt; and Nvidia &lt;NVDA&gt; rose.</p><p>EPS &lt;b guidance.</p>")
        #expect(text == ["Shares of Microsoft <MSFT US> and Nvidia <NVDA> rose.", "EPS <b guidance."])
        // The answer of the Gateway carries no time: the broker puts the present moment there when it does not know the headline.
        let body = NewsArticleBody(
            id: first.articleId, articleId: first.articleId, providerCode: first.providerCode, providerName: first.providerCode,
            timestamp: TestClock.canonicalNow.addingTimeInterval(-7 * 86_400), dayOffset: 0, minuteET: 5, timeLabel: "12:05 AM",
            headline: first.headline, relatedSymbols: [], paragraphs: text
        )
        await broker.setBehavior(.silent, forArticleId: first.articleId)
        let loading = store.startOpeningPeekNewsArticle(id: first.id)
        let line = try #require(store.peekPanelViewModel().openNewsArticle?.metadataLine)
        store.closePeekNewsArticle()
        await broker.releaseSilent()
        await loading?.value
        await broker.setBehavior(.body(body), forArticleId: first.articleId)
        for _ in 0..<2 {
            #expect(await store.openPeekNewsArticle(id: first.id))
            let open = try #require(store.peekPanelViewModel().openNewsArticle)
            #expect(open.paragraphs == text)
            #expect(open.metadataLine == line)
        }
        #expect(await store.openNewsArticle(id: first.id))
        #expect(store.tradeDetailViewModelImmediate(box: ChartBox(width: 800, height: 400)).news.openArticle?.paragraphs == text)
    }

    // MARK: - P5: HTML Sanitizer

    @Test("P5: HTML sanitizer strips script, style, picture, img, links, and comments while preserving paragraphs and plain comparisons")
    func htmlSanitizerStripsDangerousTagsAndKeepsParagraphs() {
        let raw = """
        {A:800015:L:en}!<!-- hidden comment -->
        <script type="text/javascript">window.location='https://evil.example'; alert("xss");</script>
        <style>.x { background: url(https://evil.example/bg.png); }</style>
        <p>First <b>paragraph</b> with <a href="https://evil.example/track">Reuters</a> &amp; EPS &lt; $2.00.</p>
        <picture><source srcset="https://evil.example/photo.webp"><img src="https://evil.example/photo.jpg" alt="ignored"></picture>
        <img src="https://evil.example/pixel.gif" />
        <div>Revenue rose 12% &mdash; guidance > $4.5B &amp; margins < 60%.</div>
        <p>Third line<br/>Fourth line with &#39;quotes&#39; &amp;lt;literal&amp;gt;.</p>
        <script>unclosed_payload()
        """
        let paragraphs = NewsArticleText.plainParagraphs(from: raw)
        #expect(paragraphs == [
            "First paragraph with Reuters & EPS < $2.00.",
            "Revenue rose 12% \u{2014} guidance > $4.5B & margins < 60%.",
            "Third line",
            "Fourth line with 'quotes' &lt;literal&gt;."
        ])
        let joined = paragraphs.joined(separator: "\n")
        #expect(!joined.contains("alert"))
        #expect(!joined.contains("evil.example"))
        #expect(!joined.contains("<script"))
        #expect(!joined.contains("<style"))
        #expect(!joined.contains("<picture"))
        #expect(!joined.contains("<img"))
        #expect(!joined.contains("unclosed_payload"))
        #expect(!joined.contains("hidden comment"))
    }

    @Test("P5: HTML sanitizer handles 200 paragraphs cleanly")
    func htmlSanitizer200Paragraphs() {
        let html = (1...200).map { "<p>Paragraph \($0) of the filing summary.</p>" }.joined()
        let out = NewsArticleText.plainParagraphs(from: html)
        #expect(out.count == 200)
        #expect(out.first == "Paragraph 1 of the filing summary.")
        #expect(out.last == "Paragraph 200 of the filing summary.")
    }

    // MARK: - P2 & P3: Loading, Out-of-Order Responses, Back/Row-Switch Cancellation, Shared Cache, Timeout

    @Test("P3: Headline and metadata stand immediately while loading; out-of-order answers never overwrite the newest headline")
    func immediateHeaderWhileLoadingAndOutOfOrderAnswers() async throws {
        let (store, broker, _, root) = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        defer { Task { await store.shutdown() } }

        let listVM = await openPeekNews(store: store, selection: .position(id: "NVDA"))
        #expect(listVM.newsItems.count >= 2)
        let first = listVM.newsItems[0]
        let second = listVM.newsItems[1]

        await broker.setBehavior(.manual, forArticleId: first.articleId)
        await broker.setBehavior(.manual, forArticleId: second.articleId)

        // 1. Open first headline: title & metadata stand immediately while body is loading.
        _ = store.startOpeningPeekNewsArticle(id: first.id)
        let loadingVM = store.peekPanelViewModel()
        let openWhileLoading = try #require(loadingVM.openNewsArticle)
        #expect(openWhileLoading.id == first.id)
        #expect(openWhileLoading.cleanHeadline == first.headline)
        #expect(!openWhileLoading.metadataLine.isEmpty)
        #expect(openWhileLoading.isLoading == true)
        #expect(openWhileLoading.isNoticeParagraph == true)
        await broker.waitForArticleCall(first.articleId)

        // 2. Quickly step to second headline before first answers.
        let task2 = store.startOpeningPeekNewsArticle(id: second.id)
        await broker.waitForArticleCall(second.articleId)
        #expect(store.peekPanelViewModel().openNewsArticle?.id == second.id)

        // 3. Second headline answers FIRST, then first headline answers LATE (wrong order).
        let body2 = makeCustomBody(
            id: second.articleId,
            providerCode: second.providerCode,
            headline: second.headline,
            paragraphs: ["Second article body arrived first."]
        )
        let body1 = makeCustomBody(
            id: first.articleId,
            providerCode: first.providerCode,
            headline: first.headline,
            paragraphs: ["Stale first article body arrived late."]
        )
        await broker.resumeManual(articleId: second.articleId, with: .success(body2))
        await task2?.value

        await broker.resumeManual(articleId: first.articleId, with: .success(body1))
        await Task.yield()
        await Task.yield()

        let finalOpen = try #require(store.peekPanelViewModel().openNewsArticle)
        #expect(finalOpen.id == second.id)
        #expect(finalOpen.paragraphs == ["Second article body arrived first."])
        #expect(finalOpen.isLoading == false)
    }

    @Test("P3: Going back or moving to another row before answer arrives prevents stale text from appearing")
    func backAndRowSwitchBeforeAnswerNeverShowFormerText() async throws {
        let (store, broker, _, root) = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        defer { Task { await store.shutdown() } }

        let nvdaList = await openPeekNews(store: store, selection: .position(id: "NVDA"))
        let first = try #require(nvdaList.newsItems.first)
        await broker.setBehavior(.manual, forArticleId: first.articleId)

        // A. Click Back while loading -> late answer must NOT reopen the article.
        let taskA = store.startOpeningPeekNewsArticle(id: first.id)
        await broker.waitForArticleCall(first.articleId)
        #expect(store.isPeekNewsArticleOpen)
        #expect(store.closePeekNewsArticle())
        #expect(!store.isPeekNewsArticleOpen)

        let body = makeCustomBody(
            id: first.articleId,
            providerCode: first.providerCode,
            headline: first.headline,
            paragraphs: ["Should stay hidden after Back."]
        )
        await broker.resumeManual(articleId: first.articleId, with: .success(body))
        await taskA?.value
        #expect(store.peekPanelViewModel().openNewsArticle == nil)

        // B. Switch to another row while loading -> late answer must NOT appear on AAPL.
        await broker.resetCalls()
        let taskB = store.startOpeningPeekNewsArticle(id: first.id)
        await broker.waitForArticleCall(first.articleId)
        store.setSelection(.position(id: "AAPL"))
        await store.settlePeek()
        #expect(store.peekPanelViewModel().openNewsArticle == nil)

        await broker.resumeManual(articleId: first.articleId, with: .success(body))
        await taskB?.value
        #expect(store.peekPanelViewModel().openNewsArticle == nil)
        #expect(store.peekPanelViewModel().target == .stockPosition(id: "AAPL", symbol: "AAPL"))
    }

    @Test("P2 & P3: Shared bounded cache avoids duplicate broker calls across Trade and Peek and enforces capacity")
    func sharedBoundedCacheBetweenTradeAndPeek() async throws {
        let (store, broker, _, root) = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        defer { Task { await store.shutdown() } }

        store.setNewsArticleCacheCapacity(2)

        // Load headline 1 in Peek -> broker called once.
        let nvdaVM = await openPeekNews(store: store, selection: .position(id: "NVDA"))
        let h1 = try #require(nvdaVM.newsItems.first)
        #expect(await store.openPeekNewsArticle(id: h1.id))
        #expect(await broker.callCount(forArticleId: h1.articleId) == 1)

        // Close and reopen same headline in Peek -> 0 extra broker calls.
        #expect(store.closePeekNewsArticle())
        #expect(await store.openPeekNewsArticle(id: h1.id))
        #expect(await broker.callCount(forArticleId: h1.articleId) == 1)

        // Open same headline on Trade -> uses same shared cache, still 1 call total!
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        store.selectTradeDetailTab(.news)
        store.syncTradeDetailNeeds(isVisible: true)
        await store.market.settled()
        #expect(await store.openNewsArticle(id: h1.id))
        #expect(await broker.callCount(forArticleId: h1.articleId) == 1)

        // Open headline 2 on Trade first -> 1 broker call -> open in Peek -> 0 extra calls!
        let h2 = nvdaVM.newsItems[1]
        #expect(await store.openNewsArticle(id: h2.id))
        #expect(await broker.callCount(forArticleId: h2.articleId) == 1)
        #expect(await store.openPeekNewsArticle(id: h2.id))
        #expect(await broker.callCount(forArticleId: h2.articleId) == 1)

        // Load headline 3 -> bounded cache evicts oldest so count stays <= 2.
        let h3 = nvdaVM.newsItems[2]
        #expect(await store.openPeekNewsArticle(id: h3.id))
        #expect(store.cachedNewsArticleCount == 2)
    }

    @Test("P3: Silence from broker ends after bounded time with localized sentence (English and Chinese)")
    func silenceTimeoutInEnglishAndChinese() async throws {
        // English
        do {
            let (store, broker, clock, root) = try await makeFixture(language: .english)
            defer { try? FileManager.default.removeItem(at: root) }
            defer { Task { await store.shutdown() } }

            let vm = await openPeekNews(store: store, selection: .position(id: "NVDA"))
            let first = try #require(vm.newsItems.first)
            await broker.setBehavior(.silent, forArticleId: first.articleId)

            let task = store.startOpeningPeekNewsArticle(id: first.id)
            await broker.waitForArticleCall(first.articleId)
            #expect(store.peekPanelViewModel().openNewsArticle?.isLoading == true)

            clock.advance(by: .seconds(Int64(KeelStore.defaultNewsArticleTimeoutSeconds) + 1))
            await task?.value

            let timedOut = try #require(store.peekPanelViewModel().openNewsArticle)
            #expect(timedOut.isLoading == false)
            #expect(timedOut.isNoticeParagraph == true)
            #expect(timedOut.paragraphs == ["No answer came in time."])
            await broker.releaseSilent()
        }

        // Simplified Chinese (`\u{6CA1}\u{6709}\u{53CA}\u{65F6}\u{6536}\u{5230}\u{54CD}\u{5E94}\u{3002}` = "No answer came in time.")
        do {
            let (store, broker, clock, root) = try await makeFixture(language: .simplifiedChinese)
            defer { try? FileManager.default.removeItem(at: root) }
            defer { Task { await store.shutdown() } }

            let vm = await openPeekNews(store: store, selection: .position(id: "NVDA"))
            let first = try #require(vm.newsItems.first)
            await broker.setBehavior(.silent, forArticleId: first.articleId)

            let task = store.startOpeningPeekNewsArticle(id: first.id)
            await broker.waitForArticleCall(first.articleId)
            clock.advance(by: .seconds(Int64(KeelStore.defaultNewsArticleTimeoutSeconds) + 1))
            await task?.value

            let timedOut = try #require(store.peekPanelViewModel().openNewsArticle)
            #expect(timedOut.paragraphs == ["\u{6CA1}\u{6709}\u{53CA}\u{65F6}\u{6536}\u{5230}\u{54CD}\u{5E94}\u{3002}"])
            await broker.releaseSilent()
        }
    }

    // MARK: - P4: Refusals, Unsubscribed, Empty Text, PDF, Offline, Servers Away

    @Test("P4: Unsubscribed provider, empty text, PDF, offline, and servers-away keep exact sentences in both languages")
    func refusalSentencesInEnglishAndChinese() async throws {
        // Expected Chinese strings (Rule 9: escaped Unicode with English meaning beside it)
        let zhHeadlineOnly = "IBKR \u{4EC5}\u{63D0}\u{4F9B}\u{8FD9}\u{7BC7}\u{6587}\u{7AE0}\u{7684}\u{6807}\u{9898}\u{3002}" // "IBKR gives only the headline of this article."
        let zhPDF = "\u{8FD9}\u{7BC7}\u{6587}\u{7AE0}\u{662F} PDF\u{FF0C}Keel \u{4E0D}\u{663E}\u{793A}\u{3002}" // "This article is a PDF, which Keel does not show."
        let zhOffline = "\u{672A}\u{8FDE}\u{63A5}\u{3002}\u{6062}\u{590D}\u{8FDE}\u{63A5}\u{540E}\u{4F1A}\u{5728}\u{8FD9}\u{91CC}\u{663E}\u{793A}\u{3002}" // "Not connected. This comes when the connection is back."
        let zhServersAway = "\u{6CA1}\u{6709}\u{8FDE}\u{63A5}\u{5230} IBKR \u{7684}\u{670D}\u{52A1}\u{5668}\u{3002}\u{6062}\u{590D}\u{8FDE}\u{63A5}\u{540E}\u{4F1A}\u{5728}\u{8FD9}\u{91CC}\u{663E}\u{793A}\u{3002}" // "No connection to IBKR's servers. This comes when it is back."

        for (lang, expectedHeadlineOnly, expectedPDF, expectedOffline, expectedServersAway) in [
            (
                AppLanguageChoice.english,
                "IBKR gives only the headline of this article.",
                "This article is a PDF, which Keel does not show.",
                "Not connected. This comes when the connection is back.",
                "No connection to IBKR\u{2019}s servers. This comes when it is back."
            ),
            (
                AppLanguageChoice.simplifiedChinese,
                zhHeadlineOnly,
                zhPDF,
                zhOffline,
                zhServersAway
            )
        ] {
            let (store, broker, _, root) = try await makeFixture(language: lang)
            defer { try? FileManager.default.removeItem(at: root) }
            defer { Task { await store.shutdown() } }

            let vm = await openPeekNews(store: store, selection: .position(id: "NVDA"))
            let first = try #require(vm.newsItems.first)

            // 1. Unsubscribed provider (error 10276)
            await broker.setBehavior(.error(.gatewayError(code: 10_276, message: "News feed is not subscribed.")), forArticleId: first.articleId)
            #expect(await store.openPeekNewsArticle(id: first.id))
            #expect(store.peekPanelViewModel().openNewsArticle?.paragraphs == [expectedHeadlineOnly])
            #expect(store.peekPanelViewModel().openNewsArticle?.isNoticeParagraph == true)

            // 2. Gateway gives no text (articleNotFound)
            await broker.setBehavior(.error(.articleNotFound(providerCode: first.providerCode, articleId: first.articleId)), forArticleId: first.articleId)
            #expect(await store.openPeekNewsArticle(id: first.id))
            #expect(store.peekPanelViewModel().openNewsArticle?.paragraphs == [expectedHeadlineOnly])

            // 3. Gateway returns empty body / script-only HTML -> empty sanitized paragraphs -> headline-only sentence
            let emptyBody = makeCustomBody(
                id: first.articleId,
                providerCode: first.providerCode,
                headline: first.headline,
                paragraphs: NewsArticleText.plainParagraphs(from: "<script>noop()</script><picture><img src='https://evil.example/x.png'></picture>")
            )
            await broker.setBehavior(.body(emptyBody), forArticleId: first.articleId)
            #expect(await store.openPeekNewsArticle(id: first.id))
            #expect(store.peekPanelViewModel().openNewsArticle?.paragraphs == [expectedHeadlineOnly])

            // 4. PDF keeps its own sentence
            await broker.setBehavior(.error(.articleIsPDF), forArticleId: first.articleId)
            #expect(await store.openPeekNewsArticle(id: first.id))
            #expect(store.peekPanelViewModel().openNewsArticle?.paragraphs == [expectedPDF])

            // 5. Not connected keeps its own sentence
            await broker.setBehavior(.error(.notConnected), forArticleId: first.articleId)
            #expect(await store.openPeekNewsArticle(id: first.id))
            #expect(store.peekPanelViewModel().openNewsArticle?.paragraphs == [expectedOffline])

            // 6. Servers away keeps its own sentence
            await broker.setServersAway(true)
            for _ in 0..<20 where !store.isOnlyIBKRAway {
                await Task.yield()
                await store.flushBrokerEvents()
            }
            #expect(store.isOnlyIBKRAway)
            await broker.setBehavior(.error(.notConnected), forArticleId: first.articleId)
            #expect(await store.openPeekNewsArticle(id: first.id))
            #expect(store.peekPanelViewModel().openNewsArticle?.paragraphs == [expectedServersAway])
        }
    }

    // MARK: - P2 & P6: Trade Isolation, Shared Read State, Close/Reopen, Tab Click, Escape Ladder, Up/Down

    @Test("P2 & P6: Opening in Peek leaves Trade untouched, shares read state both ways, and obeys Escape / Up / Down / close-reopen rules")
    func tradeIsolationSharedReadAndNavigationRules() async throws {
        let (store, broker, _, root) = try await makeFixture()
        defer { try? FileManager.default.removeItem(at: root) }
        defer { Task { await store.shutdown() } }

        // Put Trade on AAPL Book tab with no open article, then return to Portfolio.
        await store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
        store.selectTradeDetailTab(.book)
        await store.navigate(to: .portfolio)

        // Open Peek on NVDA stock position News tab.
        let nvdaNews = await openPeekNews(store: store, selection: .position(id: "NVDA"))
        #expect(nvdaNews.target == .stockPosition(id: "NVDA", symbol: "NVDA"))
        #expect(nvdaNews.newsItems.count >= 3)
        let h0 = nvdaNews.newsItems[0]
        let h1 = nvdaNews.newsItems[1]
        let h2 = nvdaNews.newsItems[2]
        #expect(!h0.isRead)

        // Open h0 in Peek -> uses NVDA's headline & its own provider; Trade stays untouched on AAPL Book!
        #expect(await store.openPeekNewsArticle(id: h0.id))
        let calls = await broker.calls()
        #expect(calls.last == ScriptedNewsBroker.RecordedCall(providerCode: h0.providerCode, articleId: h0.articleId))
        #expect(store.navigation.activeSymbol == "AAPL")
        #expect(store.tradeDetailState.activeTab == .book)
        #expect(store.tradeDetailState.openArticleId == nil)
        #expect(store.tradeDetailState.loadedArticle == nil)

        // Shared read state: h0 is now read in Peek AND on Trade.
        #expect(store.tradeDetailState.readArticleIds.contains(h0.id))
        #expect(store.peekPanelViewModel().newsItems.first(where: { $0.id == h0.id })?.isRead == true)

        // Reading h2 on Trade marks it read/muted in Peek too!
        await store.selectSymbol("NVDA", page: .trade, tradeSubView: .chart)
        store.selectTradeDetailTab(.news)
        store.syncTradeDetailNeeds(isVisible: true)
        await store.market.settled()
        #expect(await store.openNewsArticle(id: h2.id))
        #expect(store.peekPanelViewModel().newsItems.first(where: { $0.id == h2.id })?.isRead == true)

        // Re-open Peek on NVDA position and open h0.
        await store.navigate(to: .portfolio)
        _ = await openPeekNews(store: store, selection: .position(id: "NVDA"))
        #expect(await store.openPeekNewsArticle(id: h0.id))

        // While reading h0 (index 0): Up at top does nothing and does NOT change Portfolio row!
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .arrowUp)))
        #expect(store.peekPanelViewModel().openNewsArticle?.id == h0.id)
        #expect(store.selection == .position(id: "NVDA"))

        // Down steps to h1 without changing Portfolio row.
        #expect(await store.handlePeekKeyEvent(KeyInputEvent(key: .arrowDown)))
        #expect(store.peekPanelViewModel().openNewsArticle?.id == h1.id)
        #expect(store.selection == .position(id: "NVDA"))

        // Clicking News tab while reading returns to list.
        store.selectPeekTab(.news)
        #expect(store.peekPanelViewModel().openNewsArticle == nil)
        #expect(store.peekPanelViewModel().isNewsVisible)

        // Re-open h0, open More menu -> 3 Escapes step back one level at a time: menu -> text -> preview!
        #expect(await store.openPeekNewsArticle(id: h0.id))
        store.togglePeekMoreMenu()
        #expect(store.overlays.isPeekMoreMenuOpen)
        #expect(await store.handleEscape() == .closedPeekMoreMenu)
        #expect(!store.overlays.isPeekMoreMenuOpen)
        #expect(store.isPeekNewsArticleOpen)
        #expect(await store.handleEscape() == .closedPeekNewsArticle)
        #expect(!store.isPeekNewsArticleOpen)
        #expect(store.overlays.isPeekOpen)
        #expect(await store.handleEscape() == .closedPeekPanel)
        #expect(!store.overlays.isPeekOpen)

        // Closing while reading and reopening begins with the list!
        _ = await openPeekNews(store: store, selection: .position(id: "NVDA"))
        #expect(await store.openPeekNewsArticle(id: h0.id))
        #expect(store.isPeekNewsArticleOpen)
        store.closePeek()
        store.openPeek()
        await store.settlePeek()
        #expect(!store.isPeekNewsArticleOpen)
        #expect(store.peekPanelViewModel().openNewsArticle == nil)
        #expect(store.peekPanelViewModel().isNewsVisible)
    }
}
