// Texts in other languages are written as escapes: the repository holds them only in the *.lproj files.
import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A130 through the real window: Chinese Space key in menus, Orders time column, and narrow Trade header Delayed + Halted.
@Suite("Using words, short names and narrow Trade head", .serialized)
@MainActor
struct UsingWordsAndShortNamesTests {
    private func head(_ user: AppUser) throws -> TradeQuoteHeaderView {
        try #require(user.sight.views(of: TradeQuoteHeaderView.self).first as? TradeQuoteHeaderView)
    }

    private func waitsQuote(
        _ user: AppUser, _ symbol: String, isHalted: Bool, kind: MarketDataFeedKind, until isSo: @MainActor () -> Bool
    ) async throws -> Bool {
        let contract = try #require(user.store.equityOrIndexContract(forSymbol: symbol))
        let last = try #require(user.store.quote(for: contract)?.last)
        return await user.waits {
            if isSo() { return true }
            user.broker.publishForTests([.quoteUpdated(contractId: contract.id, quote: Quote(
                symbol: symbol, last: last, bid: last - 0.01, ask: last + 0.01, previousClose: last - 2, isHalted: isHalted,
                feedKind: kind, lastTradeTimestamp: user.clock.now
            ))])
            return false
        }
    }

    @Test("PRF-chinese-8: Portfolio right-click menu and Keyboard Shortcuts sheet show the Chinese name for Space")
    func spaceKeyInChineseMenus() async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            let spaceZh = "\u{7A7A}\u{683C}" // Space
            try await user.rightClick(.row("NVDA", in: PortfolioTableView.self))
            let menu = try #require(await user.waits { user.sight.views(of: KeelMenuView.self).first is KeelMenuView }
                ? user.sight.views(of: KeelMenuView.self).first as? KeelMenuView : nil)
            let drawn = user.drawnTexts(in: menu).map(\.text)
            #expect(drawn.contains(spaceZh) && !drawn.contains("Space"), "\(drawn)")

            await user.press(.escape)
            #expect(await user.waits { user.store.overlays.contextMenu == nil })

            // Keyboard Shortcuts window also localizes Space.
            _ = await user.store.dispatchCommand(.shortcuts)
            await user.settle()
            let shortcutsCard = user.controller.shortcutsWindowController.card
            let shortcutsDrawn = user.drawnTexts(in: shortcutsCard).map(\.text)
            #expect(shortcutsDrawn.contains(spaceZh) && !shortcutsDrawn.contains("Space"), "\(shortcutsDrawn)")
        }
    }

    @Test("A122 follow-up: in 960 wide with preview docked, Halted beside Delayed shows short Delayed uncut and keeps the full sentence as its help",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func narrowTradeHeadHaltedAndDelayed(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 960, height: 640, settings: KeelSettings(language: language)) { user in
            await user.press("2", .command)
            let head = try head(user), symbol = user.store.navigation.activeSymbol
            let loc = user.store.localizer
            await user.press(.space)
            #expect(await user.waits { user.store.overlays.isPeekOpen })
            await user.settle()

            let haltedWord = loc.string("trade.halted")
            let shortDelayed = loc.string("phrase.delayed")
            let fullDelayedHelp = loc.string("tradeDetail.tip.delayed")

            #expect(try await waitsQuote(user, symbol, isHalted: true, kind: .delayed) {
                head.display()
                return head.shownBadges.contains(haltedWord) && head.shownBadges.contains { $0.hasPrefix(shortDelayed) }
            }, "badges at 960 docked (\(language)): \(head.shownBadges)")

            // Neither badge may be cut with an ellipsis; Delayed uses its full or short tag uncut.
            #expect(head.shownBadges.allSatisfy { !$0.contains("\u{2026}") }, "cut badge: \(head.shownBadges)")
            if language == .english {
                let fullDelayed = loc.string("trade.delayedBadge")
                #expect(head.shownBadges == [haltedWord, shortDelayed] || head.shownBadges == [haltedWord, fullDelayed], "\(head.shownBadges)")
            }
            #expect(head.drawnEnd <= head.trailingControlsStartX, "\(head.drawnEnd) of \(head.trailingControlsStartX)")

            // Hovering the Delayed badge shows the full sentence as its tooltip, and hovering Halted shows its own help.
            let delayedRect = try #require(head.shownTips.first { $0.text == fullDelayedHelp }?.rect)
            let delayedInWindow = head.convert(CGPoint(x: delayedRect.midX, y: delayedRect.midY), to: nil)
            try await user.hover(over: .at(delayedInWindow.x, user.window.frame.height - delayedInWindow.y))
            #expect(head.toolTip == fullDelayedHelp, "Delayed tip: \(head.toolTip ?? "nil")")

            let haltedHelp = loc.haltedHelp(symbol)
            let haltedRect = try #require(head.shownTips.first { $0.text == haltedHelp }?.rect)
            let haltedInWindow = head.convert(CGPoint(x: haltedRect.midX, y: haltedRect.midY), to: nil)
            try await user.hover(over: .at(haltedInWindow.x, user.window.frame.height - haltedInWindow.y))
            #expect(head.toolTip == haltedHelp, "Halted tip: \(head.toolTip ?? "nil")")
        }
    }

    @Test("PRF-chinese-23: Orders table in Chinese shows localized time column heading when done-today rows stand below and localized extended mark")
    func ordersTableTimeHeadingAndExtendedMark() async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            let extOrder = try Order(
                id: "ext-row", orderId: 55, permId: 990_055, clientId: 0, contract: try Contract.stock("AMD"),
                side: .buy, orderType: "LMT", totalQuantity: 100, limitPrice: 134.06, tif: .gtc, outsideRth: true, status: .submitted
            )
            await user.broker.addOrder(ofOtherProgram: extOrder)
            await user.store.flushBrokerEvents()
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let table = user.controller.portfolioPageViewController.tableView
            let drawn = user.drawnTexts(in: table).map(\.text)
            #expect(drawn.contains("\u{5EF6}\u{957F}") && !drawn.contains("EXT"), "\(drawn)")
            if !user.controller.portfolioPageViewController.viewModel.ordersTab.doneTodayRows.isEmpty {
                #expect(drawn.contains("\u{7F8E}\u{4E1C}\u{65F6}\u{95F4}"), "\(drawn)")
            }
        }
    }
}
