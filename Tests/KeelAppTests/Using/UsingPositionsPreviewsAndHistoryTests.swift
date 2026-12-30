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

    @Test("With docked preview open every order keeps its full layout and hovered row buttons draw whole (A225)", arguments: Look.all)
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
            let page = try Self.view(PortfolioTableView.self, user), table = page.ordersTableView
            let widthsBefore = page.ordersTrackWidths.map(\.width)
            await user.press(.space)
            await Self.waitsForPreview(user)
            #expect(user.store.peekPanelViewModel().isDocked)
            // Part 2: docked preview covers the page directly without narrowing Orders columns.
            #expect(page.ordersTrackWidths.map(\.width) == widthsBefore)

            // Hover exposed left end of the selected working order row -> buttons appear inside the hovered row.
            let selIdx = try #require(table.selectedRow >= 0 ? table.selectedRow : nil)
            let rowRect = table.rect(ofRow: selIdx)
            let hoverWin = table.convert(CGPoint(x: rowRect.minX + 24, y: rowRect.midY), to: nil)
            try await user.hover(over: .at(hoverWin.x, user.window.frame.height - hoverWin.y))
            let texts = try Self.drawn(by: table), modify = loc.string("portfolio.action.modify"), cancel = loc.string("portfolio.action.cancel")
            for button in [modify, cancel] {
                #expect(texts.contains { $0.text == button && !$0.isCutOff }, "\(button) in \(texts.map(\.text))")
            }
            #expect(texts.filter(\.isCutOff).map(\.text).isEmpty)
            for order in user.store.liveOpenOrders {
                guard let price = order.limitPrice ?? order.auxPrice else { continue }
                let words = KeelFormat.price(price, isOption: order.contract.kind == .option)
                #expect(texts.contains { $0.text.contains(words) && !$0.isCutOff }, "\(words)")
            }
            // In narrow windows (1000 & 960), hover buttons draw whole with zero cut text.
            for w in [CGFloat(1000), 960] {
                user.window.setContentSize(NSSize(width: w, height: 640))
                await user.settle()
                let rRect = table.rect(ofRow: selIdx)
                let hw = table.convert(CGPoint(x: rRect.minX + 24, y: rRect.midY), to: nil)
                try await user.hover(over: .at(hw.x, user.window.frame.height - hw.y))
                let narrow = try Self.drawn(by: table)
                #expect(narrow.contains { $0.text == cancel && !$0.isCutOff } && narrow.filter(\.isCutOff).map(\.text).isEmpty, "\(narrow.filter(\.isCutOff))")
            }
        }
    }

    @Test("In a done fill of Orders, hovering shows Replay This Moment at its right end and clicking it enters replay (A225)", arguments: Look.all)
    func timeOfAFill(look: Look) async throws {
        try await AppUser.opensKeel(settings: look.settings) { user in
            user.store.selectPortfolioTab(.orders)
            await user.settle()
            let fill = try #require(user.store.liveExecutions.first)
            user.store.setSelection(.fill(id: fill.id))
            await user.settle()
            let page = try Self.view(PortfolioTableView.self, user)
            let ordTV = page.ordersTableView
            let row = try #require(ordTV.selectedRowIndexes.first), rect = ordTV.rect(ofRow: row)
            let time = try #require(page.portfolioViewModel.ordersTab.doneTodayRows.first { $0.entityId == fill.id }?.timeLabel)
            // Unhovered selected row shows time cleanly and zero buttons.
            let unhovered = try Self.drawn(by: ordTV)
            #expect(unhovered.contains { $0.text == time && !$0.isCutOff })
            #expect(ordTV.rowActionsOverlay.bodiesById.isEmpty)
            // Hovering shows Replay This Moment inside the row; clicking it enters replay.
            let hoverWin = ordTV.convert(CGPoint(x: rect.minX + 40, y: rect.midY), to: nil)
            try await user.hover(over: .at(hoverWin.x, user.window.frame.height - hoverWin.y))
            let texts = try Self.drawn(by: ordTV), name = user.store.localizer.string("portfolio.action.replayThisMoment")
            #expect(texts.contains { $0.text == name && !$0.isCutOff })
            let btn = try #require(ordTV.rowActionsOverlay.bodiesById.values.first)
            try await user.click(.at(user.place(of: btn).midX, user.place(of: btn).midY))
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
