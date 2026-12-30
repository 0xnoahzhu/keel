import AppKit
import Testing
@testable import KeelApp
@testable import KeelCore
@testable import KeelDomain
@testable import KeelSimulate
@testable import KeelStorage
@testable import KeelUI

/// Seven places as in the prototype (`PLAN.md` A209). The measures are those of its photographs: a window of 1440 by 876 below the menu bar.
@Suite("Using the app: seven places as in the prototype", .serialized)
@MainActor
struct UsingSevenPlacesA209Tests {
    private static let height: CGFloat = 876

    private func drawn(_ view: NSView) -> Set<DrawnText> {
        view.layoutSubtreeIfNeeded()
        DrawnTextRecorder.start()
        if let sheet = view.bitmapImageRepForCachingDisplay(in: view.bounds) { view.cacheDisplay(in: view.bounds, to: sheet) }
        return DrawnTextRecorder.stop()
    }

    private func pixels(_ user: AppUser, _ place: CGRect) throws -> NSBitmapImageRep {
        try #require(NSBitmapImageRep(data: try user.picture(of: place)))
    }

    /// The brightest and the darkest point of a picture, from 0 to 1.
    private func range(_ sheet: NSBitmapImageRep) -> ClosedRange<CGFloat> {
        var low: CGFloat = 1, high: CGFloat = 0
        for y in 0..<sheet.pixelsHigh {
            for x in 0..<sheet.pixelsWide {
                guard let color = sheet.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let value = (color.redComponent + color.greenComponent + color.blueComponent) / 3
                low = min(low, value)
                high = max(high, value)
            }
        }
        return low...high
    }

    // MARK: 1. Heights

    @Test("Positions: the buttons, the heads, the rows and the line above the total stand where the prototype has them")
    func heightsOfPositions() async throws {
        try await AppUser.opensKeel(height: Self.height) { user in
            let table = user.controller.portfolioPageViewController.tableView
            @MainActor func place(_ view: NSView) -> CGRect { user.place(of: view) }
            #expect(abs(place(table.tabBar).minY - 238) <= 0.5, "\(place(table.tabBar))")
            #expect(abs(place(table.stickyHeaderView).maxY - 304) <= 0.5, "\(place(table.stickyHeaderView))")
            #expect(abs(place(table.positionsScrollView).minY - 307) <= 0.5, "\(place(table.positionsScrollView))")
            #expect(abs(place(table.stickyFooterView).minY - 834) <= 0.5, "\(place(table.stickyFooterView))")
            #expect(abs(place(table.stickyFooterView).maxY - Self.height) <= 0.5)
        }
    }

    @Test("The lines of the account are 20 apart; with one line the head is 29 higher than without, with two 49")
    func linesOfTheAccount() async throws {
        try await AppUser.opensKeel(height: Self.height) { user in
            let summary = try #require(user.sight.views(of: AccountSummaryView.self).first as? AccountSummaryView)
            #expect(summary.viewModel.isDetailsExpanded)
            let widths: [CGFloat] = [4000, summary.bounds.width]
            let open = widths.map(summary.preferredHeight)
            user.store.setAccountDetailsExpanded(false)
            #expect(await user.waits { !summary.viewModel.isDetailsExpanded })
            // Without the lines 22 are left under the figures.
            let lines = zip(open, widths).map { $0 - summary.preferredHeight(forWidth: $1) + 22 }
            #expect(lines == [29, 49], "\(lines)")
        }
    }

    @Test("The list in the side bar: name, heads and rows stand where the prototype has them")
    func heightsOfTheList() async throws {
        try await AppUser.opensKeel(height: Self.height) { user in
            let pane = try #require(user.sight.views(of: ListPaneView.self).first as? ListPaneView)
            let top = user.place(of: pane).minY
            #expect(pane.titleButtonRect.minY == 8)
            #expect(user.place(of: pane.plusButton).midY - top == 21)
            #expect(user.place(of: pane.scrollView).minY - top == 64)
            let head = try #require(user.sight.views(of: WatchlistColumnHeaderButtonView.self, in: pane).first)
            #expect(user.place(of: head).minY - top == 39)
        }
    }

    @Test("Settings: the pages in the left column are 34 apart")
    func pagesOfSettings() async throws {
        try await AppUser.opensKeel { user in
            await user.press(",", .command)
            await user.turns(to: try #require(await user.opensWindow("settings")))
            await user.settle()
            // The name of the chosen page stands at the head of the page once more.
            let names = user.sight.things().filter { thing in
                thing.frame.maxX < 260 &&
                SettingsPane.allCases.contains { PhraseBook(localizer: user.store.localizer).settingsPaneTitle($0) == thing.name }
            }.sorted { $0.frame.minY < $1.frame.minY }
            var steps: Set<CGFloat> = []
            for (one, next) in zip(names, names.dropFirst()) where next.frame.minY > one.frame.minY { steps.insert(next.frame.minY - one.frame.minY) }
            #expect(names.count > 3)
            #expect(steps == [34], "\(names.map { ($0.name, $0.frame.minY) })")
        }
    }

    // MARK: 2. Order chips, the bell

    @Test("The order in a row of Positions is written in 11 points with 8 beside it, and nothing of it is cut")
    func orderChips() async throws {
        try await AppUser.opensKeel(height: Self.height) { user in
            let table = user.controller.portfolioPageViewController.tableView.positionsTableView
            let font = KeelTypography.systemFont(ofSize: 11, weight: .medium)
            var seen = 0
            for body in table.orderChipsOverlay.bodiesById.values where !body.isHidden {
                let word = try #require(drawn(body).first)
                let needs = KeelTypography.measureSingleLine(word.text, font: font).width
                #expect(ceil(word.neededSize.width) == needs, "\(word.text)")
                #expect(abs(body.frame.width - ceil(needs + 16)) <= 1, "\(word.text): \(body.frame.width)")
                #expect(body.frame.height == 24)
                seen += 1
            }
            #expect(seen >= 2)
        }
    }

    @Test("The bell: rows of 46, and See All, which VoiceOver and the tip lead to the page", arguments: [AppLanguageChoice.english, .simplifiedChinese])
    func bell(language: AppLanguageChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(language: language)) { user in
            let place = user.place(of: user.bar.bellGroup)
            try await user.click(.at(place.midX, place.midY))
            #expect(await user.nowSees(.kind(BellPopoverBodyView.self)))
            let bell = try #require(user.sight.views(of: BellPopoverBodyView.self).first as? BellPopoverBodyView)
            let rows = user.sight.views(of: NotificationRowView.self, in: bell).map(\.frame.height)
            #expect(rows.min() == 46, "\(rows)")
            #expect(bell.seeAllButton.title == (language == .english ? "See All" : "\u{67E5}\u{770B}\u{5168}\u{90E8}"))
            let page = language == .english ? "Notifications" : "\u{901A}\u{77E5}"
            #expect(bell.seeAllButton.toolTip?.contains(page) == true)
            let spoken = try #require(bell.seeAllButton.accessibilityLabel())
            #expect(spoken.contains(page) && spoken.contains(bell.seeAllButton.title), "\(spoken)")
        }
    }

    // MARK: 4. The total

    @Test("The total of Positions: no ground under the pointer and none at rest (A225: totals get no hover ground)", arguments: [AppearanceThemeChoice.dark, .light])
    func groundOfTheTotal(theme: AppearanceThemeChoice) async throws {
        try await AppUser.opensKeel(height: Self.height, settings: KeelSettings(theme: theme)) { user in
            user.marketMoves = false
            let footer = user.controller.portfolioPageViewController.tableView.stickyFooterView
            #expect(footer.bounds.height == 42)
            let place = user.place(of: footer)
            // Between the words of the first column and the first sum there is only ground.
            let spot = CGRect(x: place.minX + 160, y: place.minY + 4, width: 8, height: 30)
            try await user.hover(over: .at(300, 12))
            await user.settle()
            let rest = try range(pixels(user, spot))
            #expect(rest.upperBound - rest.lowerBound < 0.01)
            try await user.hover(over: .at(place.midX, place.minY + 20))
            await user.settle()
            let under = try range(pixels(user, spot))
            #expect(under.upperBound - under.lowerBound < 0.01)
            #expect(abs(under.upperBound - rest.upperBound) <= 0.01, "\(rest) \(under)")
            try await user.hover(over: .at(300, 12))
            await user.settle()
            #expect(try range(pixels(user, spot)) == rest)
        }
    }

    // MARK: 5. The order window

    @Test("Under Buying power after and Commission nothing stands, under Initial margin whose figure it is; sizes of the book are regular")
    func footOfTheOrderWindow() async throws {
        try await AppUser.opensKeel { user in
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184))
            #expect(await user.nowSees("Buy NVDA"))
            let cells = try #require(user.store.orderTicket()).footer.cells
            @MainActor func detail(_ id: String) -> String? { cells.first { $0.id == id }?.detail }
            #expect(detail("buyingPower") == "")
            #expect(detail("commission") == "")
            #expect(detail("margin") == "Keel estimate")
            #expect(OrderBookTwoColumnView.sizeFont == KeelTypography.figures(ofSize: 13, weight: .regular))
        }
    }

    // MARK: 6. The side bar behind Settings

    @Test("Behind another window the page names are dimmed, the chosen one too, and the number stays clear", arguments: [AppearanceThemeChoice.dark, .light])
    func namesBehindSettings(theme: AppearanceThemeChoice) async throws {
        try await AppUser.opensKeel(settings: KeelSettings(theme: theme)) { user in
            let bar = user.controller.sidebarViewController
            @MainActor func inks() async throws -> [CGFloat] {
                await user.settle()
                return try SidebarViewController.places.map { page in
                    let badge = page == .portfolio ? user.store.liveOpenOrders.filter(\.status.isWorking).count : 0
                    let row = try #require(user.sight.find(.named(user.store.accessibilityLabels.sidebarDestinationLabel(page: page, badgeCount: badge))).first)
                    let words = try range(pixels(user, CGRect(x: row.frame.minX + 37, y: row.frame.minY + 4, width: 60, height: row.frame.height - 8)))
                    return theme == .dark ? words.upperBound : words.lowerBound
                }
            }
            let front = try await inks()
            var behind = user.controller.theme
            behind.isWindowInactive = true
            bar.view.applyKeelTheme(behind)
            for (one, other) in zip(front, try await inks()) {
                if theme == .dark {
                    #expect(one > 0.85 && (0.55...0.74).contains(other), "\(one) \(other)")
                } else {
                    #expect(one < 0.16 && (0.35...0.52).contains(other), "\(one) \(other)")
                }
            }
        }
    }

    // MARK: 7. The draft on the charts

    /// Every type of order with a line of its own, at a price of the draft.
    private static let types: [(type: String, hasPrice: Bool)] = [
        ("LMT", true), ("MIT", true), ("LIT", true), ("STP", true), ("STP LMT", true), ("MIDPRICE", true),
        ("TRAIL", false), ("TRAIL MIT", false), ("MKT", false), ("REL", false), ("SNAP MID", false)
    ]

    private static func draft(_ type: String, _ side: OrderSide, _ stock: Contract, _ price: Double) -> OrderDraft {
        OrderDraft(
            contract: stock, side: side, orderType: type, quantity: 100,
            limitPrice: type == "LMT" ? price : ["LIT", "STP LMT"].contains(type) ? price + 1 : nil,
            stopPrice: type.hasPrefix("STP") ? price : nil, triggerPrice: ["MIT", "LIT"].contains(type) ? price : nil,
            trailing: type.hasPrefix("TRAIL") ? TrailingDistance.percent(2) : nil, offsetValue: ["REL", "SNAP MID"].contains(type) ? 0.05 : nil,
            priceCap: type == "MIDPRICE" ? price : nil, isTouched: true
        )
    }

    /// Three symbols on Charts, so that every tile has candles and lines.
    private func showsThreeCharts(_ user: AppUser) async throws {
        await user.store.navigate(to: .charts)
        await user.settle()
        for symbol in ["AAPL", "TSLA", "AMD", "MSFT", "META", "SPY", "QQQ", "GOOGL", "AMZN", "COST", "AVGO", "NFLX"] where tiles(user).count != 3 {
            _ = await user.store.removeSymbolFromActiveChartsSet(symbol)
            await user.settle()
        }
    }

    private func tiles(_ user: AppUser) -> [ChartCanvasView] {
        user.sight.views(of: ChartCanvasView.self, in: user.controller.chartsPageViewController.view).compactMap { $0 as? ChartCanvasView }
    }

    /// Every tag of the draft: black and white, and its first word says the side, also where it had to be made shorter.
    private func looksAt(_ canvas: ChartCanvasView, prefix: String, side: OrderSide, theme: AppearanceThemeChoice, language: AppLanguageChoice, _ what: String) throws {
        let lines = canvas.model.lines.filter { $0.id.hasPrefix(prefix) }
        #expect(!lines.isEmpty, "\(what)")
        let word = language == .english ? (side == .buy ? "Buy" : "Sell") : (side == .buy ? "\u{4E70}\u{5165}" : "\u{5356}\u{51FA}")
        for line in lines {
            #expect([.draftEntry, .draftPegged, .neutral].contains(line.tone), "\(what) \(line.label): \(line.tone)")
            #expect(line.label.hasPrefix(word), "\(what): \(line.label)")
            guard line.tagPlacement != .none, let tag = canvas.placedTags.first(where: { $0.lineId == line.id }) else { continue }
            let text = tag.text.replacing(#/^[\u2191\u2193] /#, with: "")
            #expect(text.hasPrefix(word), "\(what): \(tag.text) of \(line.label)")
            guard line.tone == .draftEntry else { continue }
            let sheet = try #require(canvas.bitmapImageRepForCachingDisplay(in: tag.frame))
            canvas.cacheDisplay(in: tag.frame, to: sheet)
            var colors = 0
            for y in 0..<sheet.pixelsHigh {
                for x in 0..<sheet.pixelsWide {
                    guard let color = sheet.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                    let parts = [color.redComponent, color.greenComponent, color.blueComponent]
                    if parts.max()! - parts.min()! > 0.25 { colors += 1 }
                }
            }
            // Only the candles at the round corners may have a colour.
            #expect(colors < sheet.pixelsHigh * sheet.pixelsWide / 50, "\(what) \(tag.text): \(colors)")
        }
    }

    @Test("The draft on the three charts is black and white, a drafted buy never red, and its tag begins with the side", arguments: [
        (AppLanguageChoice.english, AppearanceThemeChoice.dark, 1440.0), (.simplifiedChinese, .light, 1440), (.english, .light, 960), (.simplifiedChinese, .dark, 960)
    ])
    func draftOnTheCharts(language: AppLanguageChoice, theme: AppearanceThemeChoice, width: CGFloat) async throws {
        try await AppUser.opensKeel(
            width: width, height: width == 960 ? 600 : 900, settings: KeelSettings(theme: theme, language: language)
        ) { user in
            user.marketMoves = false
            let stock = try #require(user.store.equityOrIndexContract(forSymbol: "NVDA"))
            let last = try #require(user.store.quote(for: stock)?.last)
            try await showsThreeCharts(user)
            await user.store.selectSymbol("NVDA", page: .trade)
            for side in [OrderSide.buy, .sell] {
                for (type, hasPrice) in Self.types {
                    for place in hasPrice ? [1.01, 0.99] : [1] {
                        let price = (last * place).rounded()
                        let what = "\(side) \(type) \(price)"
                        await user.store.navigate(to: .trade)
                        #expect(await user.store.openOrderTicket(draft: Self.draft(type, side, stock, price), reviews: false), "\(what)")
                        await user.settle()
                        let small = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
                        try looksAt(small.chartCanvasView, prefix: "draft.", side: side, theme: theme, language: language, "order window, \(what)")
                        try looksAt(user.controller.tradePageViewController.chartCanvasView, prefix: "d:", side: side, theme: theme, language: language, "Trade, \(what)")
                        // The same words on both, whatever the figures.
                        @MainActor func words(_ canvas: ChartCanvasView, _ prefix: String) -> [String] {
                            canvas.model.lines.filter { $0.id.hasPrefix(prefix) }.map { $0.label.filter { !$0.isNumber && !",.% ".contains($0) } }.sorted()
                        }
                        #expect(words(small.chartCanvasView, "draft.") == words(user.controller.tradePageViewController.chartCanvasView, "d:"), "\(what)")
                        await user.store.navigate(to: .charts)
                        await user.settle()
                        let drawn = tiles(user).filter { $0.model.lines.contains { $0.id.hasPrefix("d:") } }
                        #expect(!drawn.isEmpty, "\(what)")
                        for tile in drawn {
                            try looksAt(tile, prefix: "d:", side: side, theme: theme, language: language, "Charts, \(what)")
                        }
                        await user.store.closeOrderWindow()
                        await user.settle()
                    }
                }
            }
        }
    }

    @Test("Stop and target of a draft keep their colours on the three charts")
    func bracketKeepsItsColours() async throws {
        try await AppUser.opensKeel { user in
            user.marketMoves = false
            try await showsThreeCharts(user)
            try await user.opensOrder(.init(.buy, 100, "NVDA", limit: 184, attachedStop: 180))
            await user.settle()
            let stops = tiles(user).compactMap { $0.model.lines.first { $0.id == "d:stop" } }
            #expect(!stops.isEmpty && stops.allSatisfy { $0.tone == .draftStop })
            await user.store.navigate(to: .trade)
            await user.settle()
            #expect(user.controller.tradePageViewController.chartCanvasView.model.lines.first { $0.id == "d:stop" }?.tone == .draftStop)
            let small = try #require(user.sight.views(of: OrderLeftChartAndBookView.self).first as? OrderLeftChartAndBookView)
            #expect(small.chartCanvasView.model.lines.first { $0.id == "draft.bracketStop" }?.tone == .draftStop)
        }
    }
}
