import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
import KeelTestSupport

/// What IB Gateway did not send, or does not keep up to date, in the opened window.
@Suite("A73: what is missing or old says so in the window")
@MainActor
struct UsingWhatIsMissingTests {
    @Test("A figure that IB did not send is a dash, and while IB resets the account the page says so", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func account(_ language: AppLanguageChoice) async throws {
        var settings = KeelSettings()
        settings.language = language
        try await AppUser.opensKeel(settings: settings) { user in
            let account = try #require(user.store.liveAccount)
            await user.broker.say([
                .accountPnLUpdated(accountId: account.accountId, pnl: LiveAccountPnLUpdate()),
                .accountUpdated(account.marked(missing: [.dayPnL, .buyingPower], isAccountReady: false)),
                .positionsUpdated(accountId: account.accountId, positions: [])
            ])
            await user.store.flushBrokerEvents()
            await user.settle()
            let words = user.store.localizer
            #expect(user.sight.things().contains { $0.name.contains(words.string("portfolio.emptyPositionsNone")) || $0.value.contains(words.string("portfolio.emptyPositionsNone")) })
            // The header draws its figures itself and tells VoiceOver nothing: this is what it draws.
            @MainActor func header(in view: NSView) -> AccountSummaryView? {
                view as? AccountSummaryView ?? view.subviews.compactMap { header(in: $0) }.first
            }
            let shown = try #require(user.window.contentView.flatMap { header(in: $0) }).viewModel
            let time = shown.accountView.figures.asOfLabel ?? "?"
            #expect(shown.freshnessStamp == words.format("account.stampResetting", time))
            for id in [AccountFigureId.dayPnL, .buyingPower] {
                #expect(shown.tiles.first { $0.id == id }?.formattedValue == KeelFormat.emDash)
            }
        }
    }

    @Test("Without a connection every row of the chain is equally pale, whether its line was open or not")
    func chainWithoutConnection() async throws {
        try await AppUser.opensKeel(longExpiry: .nvidia) { user in
            try await user.rightClick(.row("NVDA Jan 15 230 Call", in: PortfolioTableView.self))
            try await user.click(.row("Open NVDA Option Chain"))
            let page = user.controller.tradePageViewController.optionChainViewController
            #expect(await user.waits { page.viewModel.expiryId == LongExpiry.nvidia.expiryId && page.chainTableView.visibleStrikes.contains(230) })
            await user.waits(.seconds(2))
            try await user.chooses("Simulate", "Lose Connection")
            await user.settle()
            let view = try #require(user.window.contentView)
            let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: picture)
            let scale = CGFloat(picture.pixelsWide) / view.bounds.width
            /// How bright the brightest point of the price is that one would buy at.
            @MainActor func brightness(_ strike: String) throws -> CGFloat {
                let cell = try #require(user.sight.things().first { $0.name.contains("buy one") && $0.name.contains(" \(strike) Call") }).frame.insetBy(dx: 3, dy: 5)
                var most: CGFloat = 0
                for x in stride(from: cell.minX * scale, to: cell.maxX * scale, by: 1) {
                    for y in stride(from: cell.minY * scale, to: cell.maxY * scale, by: 1) {
                        most = max(most, picture.colorAt(x: Int(x), y: Int(y))?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0)
                    }
                }
                return most
            }
            let (held, other) = (try brightness("230"), try brightness("232"))
            #expect(abs(held - other) < 0.04, "\(held), \(other)")
        }
    }
}
