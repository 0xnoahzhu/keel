import AppKit
import KeelTestSupport
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
import KeelStorage
@testable import KeelUI

/// Orders beside the docked preview, `Details`, and History without its list of stocks (`PLAN.md` A89), in the real window, in both
/// languages and in both appearances. The statements are invented.
@Suite("Using the app: positions, previews and History (A89)")
@MainActor
struct UsingPositionsPreviewsAndHistoryTests {
    struct Look: Sendable, CustomStringConvertible {
        let language: AppLanguageChoice, theme: AppearanceThemeChoice
        var settings: KeelSettings {
            var settings = KeelSettings()
            (settings.theme, settings.language) = (theme, language)
            return settings
        }
        var description: String { "\(language.rawValue) \(theme.rawValue)" }
        static let all = [Look(language: .english, theme: .dark), Look(language: .simplifiedChinese, theme: .light)]
    }

    /// What `view` draws, with the room that each text had.
    private static func drawn(by view: NSView) throws -> Set<DrawnText> {
        let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        DrawnTextRecorder.start()
        view.cacheDisplay(in: view.bounds, to: image)
        return DrawnTextRecorder.stop()
    }

    private static func view<Kind: NSView>(_ kind: Kind.Type, _ user: AppUser) throws -> Kind {
        try #require(user.sight.views(of: kind).first as? Kind)
    }

    private static func waitsForPreview(_ user: AppUser) async {
        #expect(await user.waits { user.store.overlays.isPeekOpen })
        await user.settle()
    }

    // MARK: - 2. Margin Outlook

    @Test("The rows Cushion and Day trades of the margin outlook explain themselves under the pointer and to VoiceOver", arguments: Look.all)
    func marginOutlook(look: Look) async throws {
        try await AppUser.opensKeel(settings: look.settings) { user in
            let summary = try Self.view(AccountSummaryView.self, user), tile = try #require(summary.tileFrame(for: .excessLiquidity))
            try await user.click(Spot.view(summary).part(tile.midX / summary.bounds.width, tile.midY / summary.bounds.height))
            #expect(await user.waits { !user.sight.views(of: MarginOutlookPopover.self).isEmpty })
            await user.settle()
            let popover = try Self.view(MarginOutlookPopover.self, user), model = popover.viewModel, loc = user.store.localizer
            @MainActor func rows(in view: NSView) -> [NSView] { (view.toolTip == nil ? [] : [view]) + view.subviews.flatMap(rows) }
            let explained = rows(in: popover)
            #expect(explained.map(\.toolTip) == [model.cushionHelpText, model.dayTradesHelpText])
            #expect(explained.map { $0.accessibilityLabel() } == [loc.string("portfolio.margin.cushion"), loc.string("portfolio.margin.dayTradesLeft")])
            #expect(explained.map { $0.accessibilityValue() as? String } == [model.cushionText, model.dayTradesLeftText])
            #expect(explained.allSatisfy { $0.superview?.bounds.contains($0.frame) == true })
        }
    }

    // MARK: - 5. Orders

    @Test("Beside the docked preview every order is read with its price, and both buttons of the selected row are there whole", arguments: Look.all)
    func ordersBesideThePreview(look: Look) async throws {
        try await AppUser.opensKeel(settings: look.settings) { user in
            let loc = user.store.localizer
            // An order of TWS stands among them, with its mark.
            await user.broker.meetTrouble()
            await user.store.flushBrokerEvents()
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let first = try #require(user.store.liveOpenOrders.first { $0.contract.symbol == "NVDA" })
            user.store.setSelection(.order(id: first.id))
            await user.press(.space)
            await Self.waitsForPreview(user)
            #expect(user.store.peekPanelViewModel().isDocked)
            let page = try Self.view(PortfolioTableView.self, user), table = page.ordersTableView
            let texts = try Self.drawn(by: table), modify = loc.string("portfolio.action.modify"), cancel = loc.string("portfolio.action.cancel")
            for button in [modify, cancel] {
                #expect(texts.contains { $0.text == button && !$0.isCutOff }, "\(button) in \(texts.map(\.text))")
            }
            #expect(texts.filter(\.isCutOff).map(\.text).isEmpty)
            // The table is not wider than its place: nothing stands behind the preview.
            #expect(table.frame.width <= table.enclosingScrollView?.contentView.bounds.width ?? 0)
            for order in user.store.liveOpenOrders {
                guard let price = order.limitPrice ?? order.auxPrice else { continue }
                let words = KeelFormat.price(price, isOption: order.contract.kind == .option)
                #expect(texts.contains { $0.text.contains(words) && !$0.isCutOff }, "\(words)")
            }
            // In the narrowest window nothing is written under the buttons.
            user.window.setContentSize(NSSize(width: 1000, height: 640))
            await user.settle()
            let narrow = try Self.drawn(by: table)
            #expect(narrow.contains { $0.text == cancel && !$0.isCutOff } && narrow.filter(\.isCutOff).map(\.text).isEmpty, "\(narrow.filter(\.isCutOff))")
            // Nor half a price: beside the 560 pt preview at 960 wide, the separate Price cell drops when every order's own words
            // already name its price whole (both English and Chinese). Verify every working order's price is still read whole.
            user.window.setContentSize(NSSize(width: 960, height: 640))
            await user.settle()
            let narrowest = try Self.drawn(by: table), price = KeelFormat.price(first.limitPrice ?? first.auxPrice)
            #expect(narrowest.contains { $0.text.contains(price) && $0.text != price && !$0.isCutOff })
            for order in user.store.liveOpenOrders {
                guard let orderPrice = order.limitPrice ?? order.auxPrice else { continue }
                let words = KeelFormat.price(orderPrice, isOption: order.contract.kind == .option)
                #expect(narrowest.contains { $0.text.contains(words) && !$0.isCutOff }, "\(words) missing in \(narrowest.map(\.text).sorted())")
            }
            #expect(narrowest.filter(\.isCutOff).map(\.text).isEmpty)
        }
    }

    @Test("In a selected fill of Orders the time stays, and the button beside it says that it replays the moment (A190)", arguments: Look.all)
    func timeOfAFill(look: Look) async throws {
        try await AppUser.opensKeel(settings: look.settings) { user in
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let fill = try #require(user.store.liveExecutions.first)
            user.store.setSelection(.fill(id: fill.id))
            await user.settle()
            let page = try Self.view(PortfolioTableView.self, user)
            let texts = try Self.drawn(by: page.ordersTableView), name = user.store.localizer.string("portfolio.action.replayThisMoment")
            #expect(texts.contains { $0.text == name && !$0.isCutOff })
            let time = try #require(page.portfolioViewModel.ordersTab.doneTodayRows.first { $0.entityId == fill.id }?.timeLabel)
            #expect(texts.contains { $0.text == time && !$0.isCutOff })
            let row = try #require(page.ordersTableView.selectedRowIndexes.first), rect = page.ordersTableView.rect(ofRow: row)
            try await user.click(Spot.view(page.ordersTableView).part((rect.maxX - 18) / page.ordersTableView.bounds.width, rect.midY / page.ordersTableView.bounds.height))
            #expect(await user.waits { user.store.replayEngine.isReplaying })
        }
    }

    // MARK: - 6. Details

    @Test("A new subject is read from the top of Details, a click on the diluted cost goes to its section, and no value is cut", arguments: Look.all)
    func details(look: Look) async throws {
        try await AppUser.opensKeel(settings: look.settings) { user in
            let nvda = try #require(user.store.livePositions.first { $0.contract.symbol == "NVDA" && $0.contract.kind != .option })
            user.store.setSelection(.position(id: nvda.id))
            await user.press(.space)
            await Self.waitsForPreview(user)
            let head = try Self.view(PeekHeaderAndTabsView.self, user)
            let cost = try #require(head.accessibilityChildren()?.compactMap { $0 as? NSAccessibilityElement }.first {
                $0.accessibilityHelp() == user.store.localizer.string("dilutedCost.open.tip")
            })
            #expect(cost.accessibilityPerformPress())
            #expect(await user.waits { user.store.peekPanelViewModel().isDetailsVisible })
            await user.settle()
            let details = try Self.view(PeekDetailsScrollView.self, user), clip = details.scrollView.contentView
            let end = max(0, (details.scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
            #expect(clip.bounds.minY > 0 || end == 0)
            let document = try #require(details.scrollView.documentView)
            #expect(try Self.drawn(by: document).filter(\.isCutOff).map(\.text).isEmpty)

            clip.scroll(to: CGPoint(x: 0, y: end))
            // A price moves nothing.
            await user.marketMovesOnce()
            #expect(clip.bounds.minY == end)
            let option = try #require(user.store.livePositions.first { $0.contract.kind == .option })
            user.store.setSelection(.position(id: option.id))
            #expect(await user.waits { clip.bounds.minY == 0 })
            await user.settle()
            #expect(try Self.drawn(by: document).filter(\.isCutOff).map(\.text).isEmpty)
        }
    }

    // MARK: - 7. History

    @Test("Where the list of stocks has no room the field Symbol names the stock on show, and its x leads back to all", arguments: Look.all)
    func stockWithoutTheList(look: Look) async throws {
        try await AppUser.opensKeel(settings: look.settings) { user in
            await user.store.navigate(to: .history)
            await user.settle()
            let page = try Self.view(HistoryView.self, user)
            #expect(page.showsStocks)
            user.store.tradeHistory.choose(stock: "AMD")
            await user.settle()
            #expect(page.search.text.isEmpty, "the marked row says it")
            let all = page.model?.stocks.count ?? 0
            user.window.setContentSize(NSSize(width: 1000, height: 640))
            #expect(await user.waits { !page.showsStocks })
            #expect(await user.waits { page.search.text == "AMD" })
            try await user.click(Spot.view(page.search).part(1 - 13 / page.search.bounds.width, 0.5))
            #expect(await user.waits { user.store.tradeHistory.page.stock == nil })
            #expect(page.search.text.isEmpty && user.store.tradeHistory.query.isEmpty && page.model?.stocks.count == all)

            user.store.tradeHistory.choose(stock: "AMD")
            #expect(await user.waits { page.search.text == "AMD" })
            user.window.setContentSize(NSSize(width: 1440, height: 900))
            #expect(await user.waits { page.showsStocks && page.search.text.isEmpty })
        }
    }

    @Test("A fraction of a share is read whole in History", arguments: Look.all)
    func fraction(look: Look) async throws {
        try await AppUser.opensKeel(settings: look.settings) { user in
            await user.store.tradeHistory.importStatement(StatementWriter(rows: [
                StatementWriter.Row(symbol: "KO", time: "2026-11-30, 10:15:00", quantity: "1210.0371", price: "60")
            ]).data)
            await user.store.navigate(to: .history)
            await user.settle()
            for width in [1440.0, 1000] {
                user.window.setContentSize(NSSize(width: width, height: 800))
                await user.settle()
                let table = try Self.view(HistoryView.self, user).table
                #expect(try Self.drawn(by: table).contains { $0.text == "1,210.0371" && !$0.isCutOff }, "\(width)")
            }
        }
    }
}
