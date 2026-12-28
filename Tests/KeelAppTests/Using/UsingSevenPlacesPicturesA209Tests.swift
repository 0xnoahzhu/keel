import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelStorage
@testable import KeelUI

/// Semibold words in the tabs at every width of the window, and pictures of the narrow window and of a draft on the charts (`PLAN.md` A209).
@Suite("Using the app: seven places in narrow windows", .serialized)
@MainActor
struct UsingSevenPlacesPicturesA209Tests {
    private static func folder() throws -> URL {
        let room = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folder = room.appendingPathComponent(".build/pictures-of-mine")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// The room a tab leaves beside its words when they are semibold: what is left of 10 on each side.
    private func room(in bar: KeelTabBar) -> CGFloat {
        let title = KeelTypography.systemFont(ofSize: KeelControlSize.largeCapsule.fontSize, weight: .semibold)
        let count = KeelTypography.font(.subheadline, emphasized: true)
        return zip(bar.tabs, bar.tabFrames()).map { tab, frame in
            var width = KeelTypography.measureSingleLine(tab.title, font: title).width
            if let number = tab.countText, !number.isEmpty { width += 6 + KeelTypography.measureSingleLine(number, font: count).width }
            return (frame.width - width) / 2
        }.min() ?? 0
    }

    @Test("Every tab keeps the room for its words in semibold: Portfolio, Trade and the bell", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func roomOfTheTabs(language: AppLanguageChoice) async throws {
        var least: [String: CGFloat] = [:]
        for width in [960.0, 1100, 1280, 1440, 1600] {
            try await AppUser.opensKeel(width: width, height: 700, settings: KeelSettings(language: language)) { user in
                user.marketMoves = false
                for side in [WatchlistColumnLayout.minSidebarWidth, WatchlistColumnLayout.defaultSidebarWidth, WatchlistColumnLayout.maxSidebarWidth] {
                    user.store.setWatchlistSidebarWidth(side)
                    await user.store.navigate(to: .portfolio)
                    for tab in PortfolioTabId.allCases {
                        user.store.selectPortfolioTab(tab)
                        await user.settle()
                        let bar = user.controller.portfolioPageViewController.tableView.tabBar
                        let left = room(in: bar)
                        #expect(left >= 6, "\(width) \(side) \(tab)")
                        least["Portfolio"] = min(least["Portfolio"] ?? .infinity, left)
                    }
                    await user.store.navigate(to: .trade)
                    await user.settle()
                    let bar = user.controller.tradePageViewController.detailViewController.tabBar
                    #expect(room(in: bar) >= 6 && bar.frame.maxX <= (bar.superview?.bounds.width ?? 0), "Trade \(width) \(side)")
                    least["Trade"] = min(least["Trade"] ?? .infinity, room(in: bar))
                }
                let place = user.place(of: user.bar.bellGroup)
                try await user.click(.at(place.midX, place.midY))
                #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
                let bell = try #require(user.sight.views(of: BellPopoverBodyView.self).first as? BellPopoverBodyView)
                #expect(room(in: bell.tabs) >= 6 && bell.tabs.frame.maxX < bell.settingsButton.frame.minX, "bell \(width)")
                least["bell"] = min(least["bell"] ?? .infinity, room(in: bell.tabs))
            }
        }
        // The least room that is left, for the report.
        let sheet = least.sorted { $0.key < $1.key }.map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        try Data(sheet.utf8).write(to: try Self.folder().appendingPathComponent("a209-room-\(language == .english ? "en" : "zh").txt"))
    }

    @Test("Pictures: Portfolio at 960", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func portfolio(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 960, height: 700, settings: KeelSettings(theme: language == .english ? .dark : .light, language: language)) { user in
            user.marketMoves = false
            await user.settle()
            try user.takesPicture(to: try Self.folder().appendingPathComponent("a209-portfolio-960-\(language == .english ? "en" : "zh").png"))
        }
    }

    @Test("Pictures: a drafted buy above the market, Limit if Touched, in the order window, on Trade and on Charts", arguments: [
        (AppLanguageChoice.english, 1440.0, AppearanceThemeChoice.dark), (.simplifiedChinese, 960, .light)
    ])
    func draft(language: AppLanguageChoice, width: CGFloat, theme: AppearanceThemeChoice) async throws {
        try await AppUser.opensKeel(width: width, height: width == 960 ? 600 : 900, settings: KeelSettings(theme: theme, language: language)) { user in
            user.marketMoves = false
            let name = language == .english ? "en" : "zh"
            for symbol in ["AAPL", "TSLA", "AMD", "MSFT", "META", "SPY", "QQQ", "GOOGL", "AMZN", "COST", "AVGO", "NFLX"] {
                await user.store.navigate(to: .charts)
                await user.settle()
                // More than four charts are lines without candles, and those carry no prices.
                guard user.sight.views(of: ChartCanvasView.self, in: user.controller.chartsPageViewController.view).count != 3 else { break }
                _ = await user.store.removeSymbolFromActiveChartsSet(symbol)
                await user.settle()
            }
            await user.store.selectSymbol("NVDA", page: .trade)
            try await user.opensOrder(.init(.buy, 100, "NVDA", "LIT", limit: 187, trigger: 186))
            await user.settle()
            try user.takesPicture(to: try Self.folder().appendingPathComponent("a209-draft-window-\(name).png"))
            for (page, word) in [(WorkspacePageId.trade, "trade"), (.charts, "charts")] {
                await user.store.navigate(to: page)
                await user.settle()
                let view = page == .trade ? user.controller.tradePageViewController.view : user.controller.chartsPageViewController.view
                let sheet = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: sheet)
                try #require(sheet.representation(using: .png, properties: [:])).write(to: try Self.folder().appendingPathComponent("a209-draft-\(word)-\(name).png"))
            }
        }
    }
}
