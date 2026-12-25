import AppKit
import Foundation
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// `PLAN.md` A140 ("The words") in the real window: unified frozen time on one page, 1-share/1-contract order tooltips,
/// Chinese VoiceOver separators, and narrowest-window (`960x600`) + Large Text clipping audit in both languages.
@Suite("Using the app: A140 The words", .serialized, .timeLimit(.minutes(5)))
@MainActor
struct UsingStepA140WordsTests {
    private static let zhET = "\u{7F8E}\u{4E1C}"
    private static let zhFrozenSince152 = "\(zhET) 1:52 PM \u{8D77}\u{51BB}\u{7ED3}"
    private static let zhComma = "\u{3001}"

    private static let companyNames: Set<String> = Set(
        CanonicalMarket.allInstruments.map(\.name) + LockSymbolList.builtInSymbols.map(\.name)
    )

    private func allViews(in root: NSView) -> [NSView] {
        [root] + root.subviews.flatMap(allViews(in:))
    }

    // MARK: 1 — Frozen time is written one way on the entire page (both languages)

    @Test("Disconnected Portfolio page and Order window draw the exact same frozen-time format with no seconds",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func frozenTimeUnityInWindow(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            let expected = language == .simplifiedChinese ? Self.zhFrozenSince152 : "Frozen since 1:52 PM ET"

            // Open the Order window while connected so it stays open across disconnect, then disconnect.
            await user.press("b")
            #expect(await user.nowSees(.kind(OrderFormView.self)))

            await user.broker.setConnectionUp(false)
            #expect(await user.waits { !user.store.connectionState.isConnected })
            await user.settle()

            // Order window left book header uses the exact same line too.
            let bookPane = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first)
            let bookTexts = user.drawnTexts(in: bookPane).map(\.text)
            #expect(bookTexts.contains(expected), "OrderLeftChartAndBookView: \(bookTexts)")

            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))

            // ListPaneView, PortfolioTableView tab row, and AccountSummaryView freshness stamp all agree.
            let listTexts = user.drawnTexts(in: user.controller.sidebarViewController.listPaneView).map(\.text)
            let tableMark = try #require(user.controller.portfolioPageViewController.tableView.frozenMark)
            let headerTexts = user.drawnTexts(in: user.controller.portfolioPageViewController.accountSummaryView).map(\.text)

            #expect(listTexts.contains(expected), "ListPaneView: \(listTexts)")
            #expect(tableMark.text == expected, "Portfolio tab row: \(tableMark.text)")
            #expect(headerTexts.contains(expected), "AccountSummaryView: \(headerTexts)")
            #expect(!(listTexts + [tableMark.text] + headerTexts + bookTexts).contains { $0.contains(":00") })
        }
    }

    // MARK: 2 — 1-share and 1-contract quick-pick tooltips are singular

    @Test("Order form sell quick-pick tooltips use singular share and contract when holding 1")
    func singleHoldingQuickPickTooltips() async throws {
        try await AppUser.opensKeel { user in
            let nvda = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let optPos = try #require(user.store.effectivePositions.first { $0.contract.kind == .option })
            let oneShare = try Position(accountId: CanonicalMarket.accountId, contract: nvda, quantity: 1, averagePrice: 180, marketPrice: 185)
            let oneContract = try Position(
                accountId: CanonicalMarket.accountId, contract: optPos.contract, quantity: 1,
                averagePrice: optPos.averagePrice, marketPrice: optPos.marketPrice
            )
            user.broker.publishForTests([.positionsUpdated(accountId: CanonicalMarket.accountId, positions: [oneShare, oneContract])])
            #expect(await user.waits { user.store.effectivePositions.first { $0.contract.id == nvda.id }?.quantity == 1 })

            // Stock ticket: Sell NVDA
            _ = await user.store.openOrderTicket(for: nvda, side: .sell)
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let stockForm = try #require(user.sight.views(of: OrderFormView.self).first)
            let stockTips = allViews(in: stockForm).compactMap(\.toolTip)
            #expect(stockTips.contains("Sell the 1 share you hold"), "\(stockTips)")
            #expect(stockTips.contains("Sell 50% of the 1 share you hold"), "\(stockTips)")
            #expect(!stockTips.contains { $0.contains("1 shares") }, "\(stockTips)")

            // Option ticket: Sell option
            await user.press(.escape)
            #expect(await user.nowMisses(.kind(OrderFormView.self)))
            _ = await user.store.openOrderTicket(for: optPos.contract, side: .sell)
            #expect(await user.nowSees(.kind(OrderFormView.self)))
            let optForm = try #require(user.sight.views(of: OrderFormView.self).first)
            let optTips = allViews(in: optForm).compactMap(\.toolTip)
            #expect(optTips.contains("Sell the 1 contract you hold"), "\(optTips)")
            #expect(optTips.contains("Sell 50% of the 1 contract you hold"), "\(optTips)")
            #expect(!optTips.contains { $0.contains("1 contracts") }, "\(optTips)")
        }
    }

    // MARK: 3 — Chinese VoiceOver list separators in AccountSummaryView and StrategyBuilderView

    @Test("Chinese VoiceOver elements in AccountSummaryView and StrategyBuilderView use Chinese list comma")
    func chineseVoiceOverSeparators() async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: .simplifiedChinese)) { user in
            let summary = user.controller.portfolioPageViewController.accountSummaryView
            let summaryValues = (summary.accessibilityChildren() ?? [])
                .compactMap { $0 as? NSAccessibilityElement }
                .compactMap { $0.accessibilityValue() as? String }
            let chineseSummaryValues = summaryValues.filter { $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
            #expect(
                chineseSummaryValues.contains { $0.contains(Self.zhComma) } && chineseSummaryValues.allSatisfy { !$0.contains(", ") },
                "\(summaryValues)"
            )

            // Strategy builder net mark with standing leg in Chinese
            await user.press("2", .command)
            try await user.click(.named(user.store.localizer.string("trade.options")))
            let templateName = user.store.localizer.string("options.template.bull-call-spread")
            try await user.click(.named(templateName))
            let builder = try #require(user.sight.views(of: StrategyBuilderView.self).first as? StrategyBuilderView)
            await user.broker.setCompetingSessionPaused(true)
            #expect(await user.waits { user.store.market.standstills.isDataTaken })
            await user.settle()
            let builderLabels = (builder.accessibilityChildren() ?? [])
                .compactMap { $0 as? NSAccessibilityElement }
                .compactMap { $0.accessibilityLabel() }
            let badAsciiComma = builderLabels.filter { $0.contains(", ") && $0.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) } }
            #expect(badAsciiComma.isEmpty, "\(badAsciiComma)")
        }
    }

    // MARK: 4 — Narrowest window (960x600) + Large Text audit in both languages

    @Test("Every main page, Settings pane, and Shortcuts fits at 960x600 with Large Text in both languages",
          arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func narrowestWindowLargeText(_ language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(width: 960, height: 600, settings: KeelSettings(language: language, textSize: .large)) { user in
            var cutOffs: [String] = []
            @MainActor func check(_ label: String, in view: NSView) {
                let cut = user.drawnTexts(in: view)
                    .filter(\.isCutOff)
                    .map(\.text)
                    .filter { text in
                        !Self.companyNames.contains(text) && !text.hasPrefix("NVDA ") && text.count < 80
                    }
                if !cut.isEmpty {
                    cutOffs.append("\(label): \(Set(cut).sorted().joined(separator: " | "))")
                }
            }

            let root = try #require(user.window.contentView)
            // Portfolio: Positions, Orders, Filled, Gallery
            check("portfolio-positions", in: root)
            let loc = user.store.localizer
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            check("portfolio-orders", in: root)
            user.store.selectPortfolioTab(.filled)
            await user.settle()
            check("portfolio-filled", in: root)
            user.store.setDisplayMode(.gallery, for: .portfolio)
            await user.settle()
            check("portfolio-gallery", in: root)
            user.store.setDisplayMode(.list, for: .portfolio)
            user.store.selectPortfolioTab(.positions)

            // Trade: Chart + Book/Facts/News/Activity + Options
            await user.store.navigate(to: .trade)
            await user.settle()
            check("trade-chart", in: root)
            user.store.selectTradeDetailTab(.facts)
            await user.settle()
            check("trade-facts", in: root)
            user.store.selectTradeDetailTab(.activity)
            await user.settle()
            check("trade-activity", in: root)
            user.store.selectTradeDetailTab(.book)
            try await user.click(.named(loc.string("trade.options")))
            await user.settle()
            check("trade-options", in: root)
            try await user.click(.named(loc.string("trade.options")))

            // Charts, History, Notifications
            await user.store.navigate(to: .charts)
            await user.settle()
            check("charts", in: root)
            await user.store.navigate(to: .history)
            await user.settle()
            check("history", in: root)
            await user.store.navigate(to: .notifications)
            await user.settle()
            check("notifications", in: root)

            // Settings (all panes)
            for pane in SettingsPane.allCases {
                user.store.openSettings(pane: pane)
                await user.settle()
                check("settings-\(pane.rawValue)", in: user.controller.settingsWindowController.embeddedCardView)
            }
            user.store.closeAuxiliaryWindow("settings")
            await user.settle()

            // Shortcuts
            user.store.openAuxiliaryWindow("settings.shortcuts")
            await user.settle()
            check("shortcuts", in: user.controller.shortcutsWindowController.embeddedCardView)
            user.store.closeAuxiliaryWindow("settings.shortcuts")
            await user.settle()

            #expect(cutOffs.isEmpty, "Cut off at 960x600 Large Text (\(language)):\n\(cutOffs.joined(separator: "\n"))")
        }
    }
}
