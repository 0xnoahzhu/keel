import AppKit
import Foundation
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI
import KeelTestSupport

/// Controllable broker wrapping `SimulatedBroker` for AppKit window tests of `A239` (200 paragraphs, HTML tags,
/// refusals, silence, PDF, offline, out-of-order answers).
private actor AppScriptedNewsBroker: KeelBroker {
    enum Mode: Sendable {
        case delegate
        case body(NewsArticleBody)
        case error(BrokerError)
        case silent
    }

    let base: SimulatedBroker
    private var modeByArticleId: [String: Mode] = [:]
    private var silentContinuations: [CheckedContinuation<NewsArticleBody, any Error>] = []

    init(clock: any KeelClock) {
        self.base = SimulatedBroker(clock: clock)
    }

    func setMode(_ mode: Mode, forArticleId articleId: String) {
        modeByArticleId[articleId] = mode
    }

    func releaseSilent() {
        let held = silentContinuations
        silentContinuations.removeAll()
        for cont in held { cont.resume(throwing: CancellationError()) }
    }

    func connect() async throws { try await base.connect() }
    func disconnect() async { await base.disconnect() }
    nonisolated func events() -> AsyncStream<BrokerEvent> { base.events() }
    func connectionState() async -> BrokerConnectionState { await base.connectionState() }
    func hasOpenSession() async -> Bool { await base.hasOpenSession() }
    func gatewayInfo() async -> GatewayInfoSnapshot { await base.gatewayInfo() }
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
        switch modeByArticleId[articleId] ?? .delegate {
        case .delegate:
            return try await base.newsArticle(providerCode: providerCode, articleId: articleId)
        case .body(let body):
            return body
        case .error(let err):
            throw err
        case .silent:
            return try await withCheckedThrowingContinuation { cont in
                silentContinuations.append(cont)
            }
        }
    }
}

/// Real-window end-to-end tests for Step A239 (`PANEL.md` §4: a headline in the preview opens its text).
@Suite("Using the app A239: a headline in the preview opens its text", .serialized)
@MainActor
struct UsingPeekNewsA239Tests {

    private func openPeekNewsTab(_ user: AppUser, row: Spot) async throws -> PeekContainerController {
        try await user.click(row)
        await user.press(.space)
        #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
        try await user.click(.named("News", in: PeekHeaderAndTabsView.self))
        await user.store.settlePeek()
        await user.settle()
        return user.controller.peekContainerController
    }

    @Test("P1 & P2 & P6: Stock position and stock previews open headlines in place, keep size, share read state with Trade, and obey Back / News tab / Escape / Up / Down")
    func stockPositionAndStockEndToEnd() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false

            // Start Trade on AAPL Book so we can prove Peek never disturbs Trade.
            await user.store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
            user.store.selectTradeDetailTab(.book)
            try await user.chooses("View", "Portfolio")
            await user.settle()

            // Kind 1: NVDA stock position.
            let peek = try await openPeekNewsTab(user, row: .row("NVDA", in: PortfolioTableView.self))
            let listCardSize = peek.cardView.frame.size
            let windowCountBefore = NSApp.windows.count

            let headlines = peek.viewModel.newsItems
            #expect(headlines.count >= 3)
            let first = headlines[0]
            let second = headlines[1]
            #expect(!first.isRead)

            // Click first headline -> opens text in place, no new window, size unchanged!
            try await user.click(.named(first.headline, in: PeekBookAndNewsView.self))
            #expect(await user.waits { peek.bookAndNewsView.isReadingNews && peek.viewModel.openNewsArticle?.isLoading == false })
            await user.settle()

            #expect(NSApp.windows.count == windowCountBefore)
            #expect(peek.cardView.frame.size == listCardSize)
            #expect(peek.bookAndNewsView.articleView.plainText.contains(first.headline))
            #expect(await user.nowSees(.named("Back", in: PeekBookAndNewsView.self)))

            // Opening in Peek changed nothing on Trade.
            #expect(user.store.navigation.activeSymbol == "AAPL")
            #expect(user.store.tradeDetailState.activeTab == .book)
            #expect(user.store.tradeDetailState.openArticleId == nil)

            // Up at top does nothing and leaves Portfolio selection on NVDA.
            await user.press(.up)
            await user.settle()
            #expect(peek.viewModel.openNewsArticle?.id == first.id)
            #expect(user.store.selection == .position(id: "NVDA"))

            // Down steps to second headline without moving Portfolio row.
            await user.press(.down)
            #expect(await user.waits { peek.viewModel.openNewsArticle?.id == second.id && peek.viewModel.openNewsArticle?.isLoading == false })
            await user.settle()
            #expect(user.store.selection == .position(id: "NVDA"))
            #expect(peek.cardView.frame.size == listCardSize)

            // Step to last headline -> Down at bottom does nothing and does not move row.
            for _ in 0..<(headlines.count + 1) {
                await user.press(.down)
                await user.settle()
            }
            #expect(peek.viewModel.openNewsArticle?.id == headlines.last?.id)
            #expect(user.store.selection == .position(id: "NVDA"))

            // Clicking Back returns to the headline list; read headlines are muted (isRead == true).
            try await user.click(.named("Back", in: PeekBookAndNewsView.self))
            #expect(await user.waits { !peek.bookAndNewsView.isReadingNews })
            await user.settle()
            #expect(peek.viewModel.newsItems.first(where: { $0.id == first.id })?.isRead == true)
            #expect(peek.viewModel.newsItems.first(where: { $0.id == second.id })?.isRead == true)
            #expect(peek.cardView.frame.size == listCardSize)

            // While back on the News list, Down walks the Portfolio rows behind Peek as today!
            await user.press(.down)
            await user.settle()
            #expect(user.store.selection != .position(id: "NVDA"))

            // Return to NVDA (clicking the visible left portion outside the docked preview), open article, then click the News tab itself -> returns to list!
            try await user.click(.row("NVDA", in: PortfolioTableView.self).part(0.15, 0.5))
            await user.store.settlePeek()
            await user.settle()
            try await user.click(.named(first.headline, in: PeekBookAndNewsView.self))
            #expect(await user.waits { peek.bookAndNewsView.isReadingNews })
            try await user.click(.named("News", in: PeekHeaderAndTabsView.self))
            #expect(await user.waits { !peek.bookAndNewsView.isReadingNews })

            // Escape ladder: open article + open More menu -> Esc closes More -> Esc closes article -> Esc closes Peek!
            try await user.click(.named(first.headline, in: PeekBookAndNewsView.self))
            #expect(await user.waits { peek.bookAndNewsView.isReadingNews })
            user.store.togglePeekMoreMenu()
            await user.settle()
            #expect(user.store.overlays.isPeekMoreMenuOpen)

            await user.press(.escape)
            await user.settle()
            #expect(!user.store.overlays.isPeekMoreMenuOpen)
            #expect(peek.bookAndNewsView.isReadingNews)
            #expect(user.store.overlays.isPeekOpen)

            await user.press(.escape)
            await user.settle()
            #expect(!peek.bookAndNewsView.isReadingNews)
            #expect(user.store.overlays.isPeekOpen)

            await user.press(.escape)
            await user.settle()
            #expect(!user.store.overlays.isPeekOpen)

            // Reading an untouched AAPL headline on Trade marks it read/muted in Peek too!
            try await user.chooses("View", "Trade")
            await user.store.selectSymbol("AAPL", page: .trade, tradeSubView: .chart)
            try await user.click("News")
            await user.store.market.settled()
            await user.settle()
            let aaplNews = await user.store.tradeDetailViewModel(symbol: "AAPL").news
            let untouchedHeadline = try #require(aaplNews.headlines.first)
            #expect(!user.store.tradeDetailState.readArticleIds.contains(untouchedHeadline.id))
            try await user.click(.named(untouchedHeadline.cleanHeadline, in: NewsReaderView.self))
            #expect(await user.waits { user.store.tradeDetailState.readArticleIds.contains(untouchedHeadline.id) })
            try await user.chooses("View", "Portfolio")
            await user.settle()
            _ = try await openPeekNewsTab(user, row: .row("AAPL", in: PortfolioTableView.self))
            #expect(peek.viewModel.newsItems.first(where: { $0.id == untouchedHeadline.id })?.isRead == true)
            await user.press(.escape)
            await user.settle()

            // Kind 3: Stock (AMZN in sidebar Watchlist) opens headlines too, and closing + reopening begins with list.
            try await user.click(.row("AMZN", in: ListPaneView.self))
            await user.press(.space)
            #expect(await user.nowSees(.kind(PeekCommandBarView.self)))
            try await user.click(.named("News", in: PeekHeaderAndTabsView.self))
            await user.store.settlePeek()
            await user.settle()
            #expect(peek.viewModel.kind == .symbol)
            let amznFirst = try #require(peek.viewModel.newsItems.first)
            try await user.click(.named(amznFirst.headline, in: PeekBookAndNewsView.self))
            #expect(await user.waits { peek.bookAndNewsView.isReadingNews && peek.viewModel.openNewsArticle?.isLoading == false })
            #expect(peek.bookAndNewsView.articleView.plainText.contains(amznFirst.headline))

            // Close with Space and reopen -> begins with list, not article.
            await user.press(.space)
            await user.settle()
            #expect(!user.store.overlays.isPeekOpen)
            await user.press(.space)
            await user.store.settlePeek()
            await user.settle()
            #expect(!peek.bookAndNewsView.isReadingNews)
        }
    }

    @Test("P6: Return on a focused headline opens it; Up/Down while focused on list still walks rows; VoiceOver reads buttons with read/unread state and text as text")
    func keyboardReturnOnHeadlineAndVoiceOverInBothLanguages() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let peek = try await openPeekNewsTab(user, row: .row("NVDA", in: PortfolioTableView.self))
            let rows = peek.bookAndNewsView.newsHeadlineRowViews
            #expect(rows.count >= 2)

            // VoiceOver: headlines are buttons carrying unread state.
            let firstRow = rows[0]
            #expect(firstRow.accessibilityRole() == .button)
            let unreadLabel = firstRow.accessibilityLabel() ?? ""
            #expect(unreadLabel.localizedCaseInsensitiveContains("unread"))

            // Focus the first headline row (as Tab does), verify Up/Down STILL walks Portfolio rows behind Peek.
            #expect(user.window.makeFirstResponder(firstRow))
            await user.press(.down)
            await user.settle()
            #expect(user.store.selection != .position(id: "NVDA"))

            // Return to NVDA (clicking the visible left portion outside the docked preview), focus the first headline again, and press Return -> opens that headline in Peek!
            try await user.click(.row("NVDA", in: PortfolioTableView.self).part(0.15, 0.5))
            await user.store.settlePeek()
            await user.settle()
            let nvdaFirstRow = try #require(peek.bookAndNewsView.newsHeadlineRowViews.first)
            let expectedHeadline = try #require(peek.viewModel.newsItems.first).headline
            #expect(user.window.makeFirstResponder(nvdaFirstRow))
            await user.press(.return)
            #expect(await user.waits { peek.bookAndNewsView.isReadingNews && peek.viewModel.openNewsArticle?.isLoading == false })
            await user.settle()
            #expect(user.store.overlays.isPeekOpen)
            #expect(peek.bookAndNewsView.articleView.plainText.contains(expectedHeadline))

            // VoiceOver while article is open: Back is a button, article body is text (textArea), not button.
            #expect(peek.bookAndNewsView.backButton.accessibilityRole() == .button)
            let bodyAX = peek.bookAndNewsView.articleView.bodyTextView
            #expect(bodyAX.accessibilityRole() == .textArea)
            #expect(bodyAX.accessibilityValue()?.contains(expectedHeadline) == true)

            // Go back to list: VoiceOver now reads the first headline as "read".
            await user.press(.escape)
            await user.settle()
            let afterRow = try #require(peek.bookAndNewsView.newsHeadlineRowViews.first)
            let readLabel = afterRow.accessibilityLabel() ?? ""
            #expect(readLabel.localizedCaseInsensitiveContains("read") && !readLabel.localizedCaseInsensitiveContains("unread"))

            // VoiceOver press opens headline in Chinese too (`\u{5DF2}\u{8BFB}` = read, `\u{672A}\u{8BFB}` = unread, `\u{8FD4}\u{56DE}` = Back).
            try await user.store.setLanguage(.simplifiedChinese)
            await user.settle()
            let zhFirst = try #require(peek.bookAndNewsView.newsHeadlineRowViews.first)
            let zhSecond = peek.bookAndNewsView.newsHeadlineRowViews[1]
            #expect((zhFirst.accessibilityLabel() ?? "").contains("\u{5DF2}\u{8BFB}"))
            #expect((zhSecond.accessibilityLabel() ?? "").contains("\u{672A}\u{8BFB}"))
            #expect(zhSecond.accessibilityPerformPress())
            #expect(await user.waits { peek.bookAndNewsView.isReadingNews })
            await user.settle()
            #expect(peek.bookAndNewsView.backButton.title == "\u{8FD4}\u{56DE}")
        }
    }

    @Test("P1 & P3: Row behind changes its place while text is open; floating preview opens and closes headlines on first click")
    func rowReordersWhileReadingAndFloatingPreview() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            let peek = try await openPeekNewsTab(user, row: .row("NVDA", in: PortfolioTableView.self))
            let first = try #require(peek.viewModel.newsItems.first)
            try await user.click(.named(first.headline, in: PeekBookAndNewsView.self))
            #expect(await user.waits { peek.bookAndNewsView.isReadingNews && peek.viewModel.openNewsArticle?.isLoading == false })

            // Re-sort the Portfolio Positions table behind Peek so NVDA changes row index.
            let beforeIndex = await user.store.portfolioViewModel().positionsTab.rows.firstIndex { $0.positionId == "NVDA" || $0.id == "NVDA" }
            user.store.togglePortfolioSort(column: .symbol)
            await user.settle()
            let afterAsc = await user.store.portfolioViewModel().positionsTab.rows.firstIndex { $0.positionId == "NVDA" || $0.id == "NVDA" }
            if afterAsc == beforeIndex {
                user.store.togglePortfolioSort(column: .symbol)
                await user.settle()
            }
            let afterIndex = await user.store.portfolioViewModel().positionsTab.rows.firstIndex { $0.positionId == "NVDA" || $0.id == "NVDA" }
            #expect(afterIndex != beforeIndex)
            // Article stays open on NVDA!
            #expect(peek.bookAndNewsView.isReadingNews)
            #expect(peek.viewModel.openNewsArticle?.id == first.id)

            // Drag preview to float -> article stays open, Back works, and headline click works while floating!
            try await user.drag(.at(1130, 85), by: CGVector(dx: -380, dy: 160))
            await user.settle()
            #expect(user.store.overlays.isPeekFloating)
            #expect(peek.bookAndNewsView.isReadingNews)
            try await user.click(.named("Back", in: PeekBookAndNewsView.self))
            #expect(await user.waits { !peek.bookAndNewsView.isReadingNews })
            try await user.click(.named(first.headline, in: PeekBookAndNewsView.self))
            #expect(await user.waits { peek.bookAndNewsView.isReadingNews })

            // Inside the real non-activating PeekFloatingPanel (`canBecomeKey == false`), Back and headlines accept first mouse.
            let panel = peek.ensureFloatingPanel()
            #expect(!panel.canBecomeKey)
            let originalSuperview = try #require(peek.cardView.superview)
            panel.contentView?.addSubview(peek.cardView)
            #expect(peek.bookAndNewsView.backButton.acceptsFirstMouse(for: nil))
            _ = user.store.closePeekNewsArticle()
            await user.settle()
            let rowView = try #require(peek.bookAndNewsView.newsHeadlineRowViews.first)
            #expect(rowView.acceptsFirstMouse(for: nil))
            originalSuperview.addSubview(peek.cardView)
            await user.settle()
        }
    }

    @Test("P5: 200-paragraph article scrolls inside fixed-size preview; script/style/picture HTML renders as plain text only in light and dark")
    func longArticleScrollingAndUntrustedHtmlRendering() async throws {
        OffscreenRenderer.prepareHeadlessApplication()
        let clock = TestClock()
        let broker = AppScriptedNewsBroker(clock: clock)
        let (store, root) = try await KeelStore.makeInMemoryTestStore(clock: clock, broker: broker)
        defer { try? FileManager.default.removeItem(at: root) }
        try await store.start()
        defer { Task { await store.shutdown() } }

        let winCtrl = MainWindowController(store: store, createLiveWindow: false)
        winCtrl.workspaceRootView.frame = CGRect(origin: .zero, size: KeelMetrics.windowDefaultSize)
        store.setSelection(.position(id: "NVDA"))
        store.openPeek()
        store.selectPeekTab(.news)
        await store.settlePeek()
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let peek = winCtrl.peekContainerController
        let initialCardSize = peek.cardView.frame.size
        let headlines = peek.viewModel.newsItems
        #expect(headlines.count >= 2)

        // 1. 200 paragraphs -> scrolls inside Peek while card size does NOT change!
        let longBody = NewsArticleBody(
            id: headlines[0].articleId,
            articleId: headlines[0].articleId,
            providerCode: headlines[0].providerCode,
            providerName: "Dow Jones",
            timestamp: TestClock.canonicalNow,
            dayOffset: 0,
            minuteET: 775,
            timeLabel: "12:55 PM",
            headline: headlines[0].headline,
            relatedSymbols: ["NVDA", "AMD"],
            paragraphs: (1...200).map { "Paragraph \($0): chip demand stayed firm across cloud and enterprise buyers." }
        )
        await broker.setMode(.body(longBody), forArticleId: headlines[0].articleId)
        #expect(await store.openPeekNewsArticle(id: headlines[0].id))
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        #expect(peek.cardView.frame.size == initialCardSize)
        let textView = peek.bookAndNewsView.articleView.bodyTextView
        #expect(textView.frame.height > peek.bookAndNewsView.articleView.bounds.height * 5)
        peek.bookAndNewsView.articleView.scrollToOffsetY(500)
        #expect(peek.bookAndNewsView.articleView.scrollOffsetY > 400)
        // Sticky Back button remains at top of body even after scrolling 500 pt down!
        #expect(peek.bookAndNewsView.backButton.frame.minY < 20)

        // Light & Dark rendering both non-blank at fixed card size.
        let light = try OffscreenRenderer.renderPNGData(view: peek.cardView, appearance: .aqua)
        let dark = try OffscreenRenderer.renderPNGData(view: peek.cardView, appearance: .darkAqua)
        #expect(!light.isEmpty && !dark.isEmpty)

        // 2. Malicious HTML (script, style, picture, img, links) -> plain text only, zero links or attachments!
        let hostileBody = NewsArticleBody(
            id: headlines[1].articleId,
            articleId: headlines[1].articleId,
            providerCode: headlines[1].providerCode,
            providerName: "Briefing.com",
            timestamp: TestClock.canonicalNow,
            dayOffset: 0,
            minuteET: 695,
            timeLabel: "11:35 AM",
            headline: headlines[1].headline,
            relatedSymbols: ["NVDA"],
            paragraphs: NewsArticleText.plainParagraphs(from: "<script>alert('xss')</script><style>body{display:none}</style><p>Safe lead text from <a href=\"https://evil.example\">Wire</a>.</p><picture><source srcset=\"https://evil.example/a.webp\"><img src=\"https://evil.example/b.png\"></picture><p>Second safe paragraph.</p>")
        )
        await broker.setMode(.body(hostileBody), forArticleId: headlines[1].articleId)
        #expect(await store.openPeekNewsArticle(id: headlines[1].id))
        winCtrl.syncFromStore()
        winCtrl.workspaceRootView.layoutSubtreeIfNeeded()

        let renderedText = peek.bookAndNewsView.articleView.plainText
        #expect(renderedText.contains("Safe lead text from Wire."))
        #expect(renderedText.contains("Second safe paragraph."))
        #expect(!renderedText.contains("alert"))
        #expect(!renderedText.contains("display:none"))
        #expect(!renderedText.contains("evil.example"))
        #expect(!renderedText.contains("<script"))
        #expect(!renderedText.contains("<picture"))
        #expect(!textView.isAutomaticLinkDetectionEnabled)
        #expect(!textView.importsGraphics)

        // Verify zero NSAttributedString `.link` or `.attachment` attributes exist anywhere in textStorage.
        if let storage = textView.textStorage {
            let fullRange = NSRange(location: 0, length: storage.length)
            var foundLinkOrAttachment = false
            storage.enumerateAttributes(in: fullRange) { attrs, _, _ in
                if attrs[.link] != nil || attrs[.attachment] != nil {
                    foundLinkOrAttachment = true
                }
            }
            #expect(!foundLinkOrAttachment)
        }

        // 3. Refusal (unsubscribed provider), PDF, and offline sentences render inside the shared article view.
        if headlines.count >= 3 {
            let third = headlines[2]
            await broker.setMode(.error(.gatewayError(code: 10_276, message: "News feed is not subscribed.")), forArticleId: third.articleId)
            #expect(await store.openPeekNewsArticle(id: third.id))
            winCtrl.syncFromStore()
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            #expect(peek.bookAndNewsView.articleView.plainText.contains("IBKR gives only the headline of this article."))

            await broker.setMode(.error(.articleIsPDF), forArticleId: third.articleId)
            #expect(await store.openPeekNewsArticle(id: third.id))
            winCtrl.syncFromStore()
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            #expect(peek.bookAndNewsView.articleView.plainText.contains("This article is a PDF, which Keel does not show."))

            await broker.setMode(.error(.notConnected), forArticleId: third.articleId)
            #expect(await store.openPeekNewsArticle(id: third.id))
            winCtrl.syncFromStore()
            winCtrl.workspaceRootView.layoutSubtreeIfNeeded()
            #expect(peek.bookAndNewsView.articleView.plainText.contains("Not connected. This comes when the connection is back."))
        }
    }
}
