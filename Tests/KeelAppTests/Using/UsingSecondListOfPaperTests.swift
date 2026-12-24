import AppKit
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelStorage
import KeelTestSupport
@testable import KeelUI
import Testing

/// A116: what the paper Gateway showed, in front of the real window and in Chinese.
@Suite("Using: the second list of the paper Gateway (A116)", .serialized)
@MainActor
struct UsingSecondListOfPaperTests {
    private static let zzta = OtherMarketBroker.contract(for: "ZZTA")

    private func inLanguage(_ language: AppLanguageChoice = .simplifiedChinese, _ work: (WholeWorkspace) async throws -> Void) async throws {
        let app = try await WholeWorkspace()
        try await app.store.changeSetting(.language(language))
        await app.settle()
        try await work(app)
        await app.close()
    }

    private func drawn(_ view: NSView) throws -> [DrawnText] {
        view.layoutSubtreeIfNeeded()
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        DrawnTextRecorder.start()
        view.cacheDisplay(in: view.bounds, to: picture)
        return Array(DrawnTextRecorder.stop())
    }

    @Test("2: a stock without a trade today: the close by name and a dash for the change, in the list and at the head of Trade", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func noTradeToday(_ language: AppLanguageChoice) async throws {
        try await inLanguage(language) { app in
            await app.broker.emit(.quoteUpdated(contractId: Self.zzta.id, quote: Quote(symbol: "ZZTA", last: nil, previousClose: 9.13, markPrice: 9.02, volume: 0)))
            await app.settle()
            let texts = try drawn(app.window.workspaceRootView)
            let close = app.store.localizer.string("quote.close")
            #expect(texts.filter { $0.text == "9.13" }.count >= 2, "\(texts.map(\.text))")
            // Once at the head, and once in the row, where there is room for it beside a symbol of any length.
            #expect(texts.filter { $0.text == close }.count == 2, "\(texts.map(\.text))")
            #expect(!texts.contains { $0.text.contains("9.02") })
            for one in texts where one.text == "9.13" || one.text == close { #expect(!one.isCutOff, "\(one.text): \(one.availableSize)") }
        }
    }

    @Test("2: the order window and the review of a closing order name the close as well, at the head and above the chart")
    func noTradeTodayInTheOrderWindow() async throws {
        try await inLanguage { app in
            let close = "\(app.store.localizer.string("quote.close")) \(KeelFormat.emDash)"
            @MainActor func look(_ place: String) async throws {
                await app.broker.emit(.quoteUpdated(contractId: Self.zzta.id, quote: Quote(symbol: "ZZTA", last: nil, previousClose: 9.13, markPrice: 9.02, volume: 0)))
                await app.settle()
                let texts = try drawn(app.window.workspaceRootView)
                #expect(texts.filter { $0.text == close }.count == 2, "\(place): \(texts.map(\.text))")
                #expect(texts.filter { $0.text == "9.13" }.count >= 2, "\(place): \(texts.map(\.text))")
                for one in texts where one.text == close { #expect(!one.isCutOff, "\(place): \(one.availableSize)") }
            }
            #expect(await app.store.openOrderTicket(for: Self.zzta, side: .buy))
            try await look("the form")
            await app.store.closeOrderWindow()
            await app.settle()
            #expect(await app.store.openClosingReview(contractId: Self.zzta.id))
            try await look("the review")
        }
    }

    @Test("4: the outlook of an account without options has no part about the days after an expiry")
    func marginOutlook() async throws {
        try await inLanguage { app in
            await app.store.navigate(to: .portfolio)
            app.store.toggleMarginOutlookPopover()
            await app.settle()
            let model = try #require(app.window.workspaceRootView.firstSubview(AccountSummaryView.self)).viewModel.marginOutlook
            #expect(model.postExpirationTitle.isEmpty, "\(model.postExpirationTitle)")
            let texts = try drawn(app.window.workspaceRootView).map(\.text)
            #expect(texts.contains(app.store.localizer.string("portfolio.margin.title")), "\(texts)")
            #expect(!texts.contains { $0.contains("Upcoming") }, "\(texts)")
        }
    }

    @Test("5 and 6: the line under the book is Chinese in one piece, and the prints that are missing are a line with their two times")
    func bookAndPrints() async throws {
        try await inLanguage { app in
            app.store.selectTradeDetailTab(.book)
            await app.settle()
            let start = app.clock.now
            await app.broker.emit(.tradePrint(contractId: Self.zzta.id, print: TradePrint(timestamp: start, price: 7.31, size: 100, venue: "NASDAQ")))
            var next = TradePrint(timestamp: start.addingTimeInterval(367), price: 7.35, size: 100, venue: "NASDAQ")
            next.missingSince = start
            await app.broker.emit(.tradePrint(contractId: Self.zzta.id, print: next))
            await app.broker.emit(.depthUpdated(contractId: Self.zzta.id, book: OrderBookSnapshot(
                symbol: "ZZTA", bids: [DepthLevel(price: 7.30, size: 100, marketMaker: "IEX")],
                asks: [DepthLevel(price: 7.36, size: 100, marketMaker: "BATS")], isFullDepthSubscribed: true,
                note: "Without the depth of NYSE, ARCA."
            )))
            await app.settle()
            let texts = try drawn(app.window.workspaceRootView)
            let gap = texts.first { $0.text.contains(KeelStore.timeWithSeconds(EasternWallTime(date: start))) && $0.text.contains(KeelStore.timeWithSeconds(EasternWallTime(date: next.timestamp))) }
            #expect(gap != nil && gap?.isCutOff == false, "\(texts.map(\.text))")
            #expect(texts.contains { $0.text.contains("NYSE\u{3001}ARCA") }, "\(texts.map(\.text))")
            #expect(!texts.contains { $0.text.contains("Without the depth") })
        }
    }
}
